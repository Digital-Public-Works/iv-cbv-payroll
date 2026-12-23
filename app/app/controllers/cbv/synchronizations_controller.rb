class Cbv::SynchronizationsController < Cbv::BaseController
  # How long the applicant waits on this page before we give up and send them to the failure page.
  # Set based on actual prod data to give best result as of 12/23/2026
  SYNC_TIMEOUT = 12.minutes

  before_action :set_payroll_account, only: %i[show update]
  before_action :redirect_if_sync_finished, only: %i[show]
  before_action :redirect_if_sync_gave_up, only: %i[show]
  before_action :start_sync_wait, only: %i[show update]
  before_action :redirect_if_sync_timed_out, only: %i[show]
  skip_after_action :capture_page_view, only: %i[update]
  skip_before_action :record_cbv_activity, only: %i[update]

  def show
  end

  def update
    if @payroll_account&.job_status("accounts") == :failed
      # argyle throws a "system_error" in the payload of "accounts.updated" webhook.
      # The "accounts" sync status will be set to :failed in that case. The sync status will be :unsupported for pinwheel.
      render turbo_stream: turbo_stream.action(:redirect, cbv_flow_synchronization_failures_path)
    elsif @payroll_account&.has_fully_synced? && completed_sync_shown?
      render turbo_stream: turbo_stream.action(
        :redirect,
        cbv_flow_payment_details_path(user: { account_id: @payroll_account.aggregator_account_id })
      )
    elsif sync_gave_up?
      render turbo_stream: turbo_stream.action(:redirect, cbv_flow_synchronization_failures_path)
    elsif sync_timed_out?
      give_up_on_sync
      render turbo_stream: turbo_stream.action(:redirect, cbv_flow_synchronization_failures_path)
    else
      # When the sync first finishes, show every indicator as complete (and let
      # screen readers announce it) for one poll before redirecting on the next.
      session[:completed_sync_shown] = @payroll_account.aggregator_account_id if @payroll_account&.has_fully_synced?

      # Morph rather than replace so the indicator nodes persist between polls;
      # otherwise every poll re-creates the spinners and restarts their rotation.
      render turbo_stream: turbo_stream.replace(:synchronization, partial: "status", method: :morph)
    end
  end

  private

  def completed_sync_shown?
    session[:completed_sync_shown] == @payroll_account.aggregator_account_id
  end

  def redirect_if_sync_finished
    if @payroll_account&.has_fully_synced?
      redirect_to cbv_flow_payment_details_path(user: { account_id: @payroll_account.aggregator_account_id })
    end
  end

  def set_payroll_account
    account_id = params[:user][:account_id]

    @payroll_account = @cbv_flow.payroll_accounts.find_by(aggregator_account_id: account_id)
  end

  # An account already marked failed (timed out earlier, or a system error) has nothing left to wait for.
  def sync_gave_up?
    @payroll_account.present? && @payroll_account.sync_failed? && !@payroll_account.has_fully_synced?
  end

  def redirect_if_sync_gave_up
    redirect_to cbv_flow_synchronization_failures_path if sync_gave_up?
  end

  # The clock starts when the applicant first reaches this page for an account, not at the first
  # webhook, so it also runs when no webhook ever arrives. A reload keeps the clock; another account restarts it.
  def start_sync_wait
    return if sync_wait&.dig("account") == sync_wait_key

    session[:sync_wait] = { "account" => sync_wait_key, "started_at" => Time.current.to_i }
  end

  # The account id comes from the URL and the session is a cookie, so keep a short digest, not the id itself.
  def sync_wait_key
    @sync_wait_key ||= Digest::SHA256.hexdigest(params[:user][:account_id].to_s).first(16)
  end

  def sync_wait
    session[:sync_wait]
  end

  def sync_wait_seconds
    Time.current.to_i - sync_wait["started_at"].to_i
  end

  # A finished sync is never timed out: it moves on to payment details instead.
  def sync_timed_out?
    return false if @payroll_account&.has_fully_synced?

    sync_wait_seconds >= SYNC_TIMEOUT.to_i
  end

  def redirect_if_sync_timed_out
    return unless sync_timed_out?

    give_up_on_sync
    redirect_to cbv_flow_synchronization_failures_path
  end

  # The account is marked failed, so the applicant is not sent back here to wait again and a late
  # webhook no longer turns it into a synced account. With no account yet there is nothing to mark,
  # and coming back to this page starts a new clock.
  def give_up_on_sync
    attributes = sync_timed_out_attributes
    session.delete(:sync_wait)
    return unless mark_sync_failed

    Rails.logger.warn("Sync page timed out for CbvFlow #{@cbv_flow.id} after #{attributes[:wait_seconds]}s")
    NewRelic::EventLogger.track(TrackEvent::ApplicantSyncTimedOut, attributes)
    event_logger.track(TrackEvent::ApplicantSyncTimedOut, request, attributes)
  end

  # False when another request has already marked this account, so the events are sent once.
  def mark_sync_failed
    return true if @payroll_account.nil?

    @payroll_account.with_lock do
      next false unless @payroll_account.sync_unknown? || @payroll_account.sync_in_progress?

      @payroll_account.update!(synchronization_status: :failed)
    end
  end

  def sync_timed_out_attributes
    attributes = {
      time: Time.current.to_i,
      cbv_applicant_id: @cbv_flow.cbv_applicant_id,
      cbv_flow_id: @cbv_flow.id,
      client_agency_id: @cbv_flow.client_agency_id,
      device_id: @cbv_flow.device_id,
      invitation_id: @cbv_flow.cbv_flow_invitation_id,
      timeout_seconds: SYNC_TIMEOUT.to_i,
      wait_seconds: sync_wait_seconds,
      payroll_account_found: @payroll_account.present?
    }
    return attributes unless @payroll_account

    job_statuses = @payroll_account.supported_jobs.to_h { |job| [ :"#{job}_status", @payroll_account.job_status(job).to_s ] }
    attributes.merge(job_statuses).merge(
      aggregator_name: @payroll_account.class.name.demodulize.downcase,
      synchronization_status: @payroll_account.synchronization_status,
      seconds_since_sync_started: (Time.current - @payroll_account.sync_started_at).to_i,
      webhook_events_received: @payroll_account.webhook_events.map(&:event_name).uniq.sort.join(",")
    )
  end
end
