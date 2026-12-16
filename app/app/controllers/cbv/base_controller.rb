class Cbv::BaseController < ApplicationController
  include CbvFlowTabBinding

  before_action :set_cbv_origin, :set_cbv_flow, :ensure_cbv_flow_not_yet_complete, :prevent_back_after_complete
  before_action :record_cbv_activity
  helper_method :agency_url, :next_path, :get_comment_by_account_id, :current_agency
  # capture the page view in mixpanel if it properly responded and rendered, and is actually a page view (not turbo)
  after_action :capture_page_view, if: -> {
    response.successful? &&
      request.format.html? &&
      !(defined?(turbo_frame_request?) && turbo_frame_request?)
  }

  private

  def show_translate_button?
    true
  end

  def set_cbv_flow
    if params[:token].present?
      invitation = CbvFlowInvitation.find_by(auth_token: params[:token])

      unless invitation
        return redirect_to(root_url, flash: { alert: t("cbv.error_invalid_token") })
      end

      bust_partner_cache(invitation.client_agency_id) if params[:cache_buster] == "true"

      # if invitation has expired redirect to expired page
      if invitation.expired?
        track_expired_event(invitation)
        return redirect_to(cbv_flow_expired_invitation_path(client_agency_id: invitation.client_agency_id))
      end

      # make sure the invitation is still valid - specifically ensure the method of ingress has not been turned off for the partner
      unless invitation_flow_still_open?(invitation)
        Rails.logger.info("Refusing invitation #{invitation.id}: that flow is no longer enabled for #{invitation.client_agency_id}")
        return redirect_to(root_url, flash: { info: t("cbv.error_invalid_link") })
      end

      # check backstop of how many times an invitation can be used to prevent runaway costs from a bot or something
      if invitation.at_flow_limit?
        Rails.logger.warn("Invitation #{invitation.id} reached flow limit")
        NewRelic::EventLogger.track(TrackEvent::InvitationLimitReached, {
          invitation_id: invitation.id,
          client_agency_id: invitation.client_agency_id,
          cbv_flow_count: invitation.cbv_flows.count
        })
        return redirect_to(root_url, flash: { alert: t("cbv.error_invitation_limit_reached") })
      end

      # entry point from GenericLinkController
      generic = session.delete(:cbv_generic_entry).present?

      @cbv_flow = CbvFlow.create_from_invitation(invitation, cookies.permanent.signed[:device_id], generic: generic)
      session[:cbv_flow_id] = @cbv_flow.id
      cookies.permanent.encrypted[:cbv_applicant_id] = @cbv_flow.cbv_applicant_id
      track_invitation_clicked_event(invitation, @cbv_flow)

    elsif session[:cbv_flow_id]
      begin
        @cbv_flow = CbvFlow.find(session[:cbv_flow_id])
      rescue ActiveRecord::RecordNotFound
        reset_cbv_session!
        return redirect_to root_url(cbv_flow_timeout: true)
      end

      redirect_for_tab_flow_mismatch if tab_flow_mismatch?(@cbv_flow)
    else
      track_deeplink_without_cookie_event
      redirect_to root_url(cbv_flow_timeout: true), flash: { slim_alert: { type: "info", message_html: t("cbv.error_missing_token_html") } }
    end
  end

  # Manual override to bust the cache of a partner config for immediate re-read
  def bust_partner_cache(client_agency_id)
    Rails.logger.info("Busting cached partner config and translations for #{client_agency_id} (cache_buster param)")

    ClientAgencyConfig.expire(client_agency_id)
    partner_config = PartnerConfig.find_by(partner_id: client_agency_id)
    PartnerTranslation.expire_cache_for_partner(partner_config) if partner_config
  end

  # ensure the invitation being used is of a type the partner currently has enabled. This could become relevant if
  # we were to 'turn off' specific types for a partner or wrap up a pilot or something
  def invitation_flow_still_open?(invitation)
    agency = agency_config[invitation.client_agency_id]
    return false if agency.nil?

    invitation.auto_created? ? agency.generic_flow_available? : agency.invitation_flow_available?
  end

  def set_cbv_origin
    origin_param = params.fetch(:origin, "")
    if origin_param.present?
      # If we get a param, use it to overwrite the origin.
      # This helps us meet the state expectation that somebody who clicks a second link should switch to that origin in our tracking.
      origin = origin_param
    elsif origin_param.blank? and session[:cbv_origin].blank?
      # If we don't get a param, and if we don't already have an origin, regress to the default.
      # This preserves defaulting behavior.
      agency = agency_config[detect_client_agency_from_domain]
      origin = agency&.default_origin
    else
      # Otherwise, do not change the origin.
      # This lets an origin captured at the generic entry point survive the
      # redirect into the tokenized link.
      return
    end

    if origin.present?
      session[:cbv_origin] = origin.strip.downcase.gsub(/\s+/, "_").first(64)
    end
  end

  def ensure_cbv_flow_not_yet_complete
    return unless @cbv_flow && @cbv_flow.complete?

    redirect_to(cbv_flow_success_path)
  end

  def current_agency
    return unless @cbv_flow.present? && @cbv_flow.client_agency_id.present?

    @current_agency ||= agency_config[@cbv_flow.client_agency_id]
  end

  def next_path
    case params[:controller]
    when "cbv/generic_links"
      cbv_flow_entry_path
    when "cbv/landing_pages"
      cbv_flow_entry_path
    when "cbv/entries"
      cbv_flow_employer_search_path
    when "cbv/employer_searches"
      cbv_flow_synchronizations_path
    when "cbv/synchronizations"
      cbv_flow_payment_details_path
    when "cbv/missing_results"
      cbv_flow_applicant_information_path
    when "cbv/payment_details"
      cbv_flow_add_job_path
    when "cbv/other_jobs"
      cbv_flow_applicant_information_path
    when "cbv/applicant_informations"
      cbv_flow_summary_path
    when "cbv/summaries"
      cbv_flow_submits_path
    when "cbv/submits"
      cbv_flow_success_path
    end
  end

  def pinwheel
    pinwheel_for(@cbv_flow)
  end

  def argyle
    argyle_for(@cbv_flow)
  end

  def agency_url
    current_agency&.agency_contact_website
  end

  def get_comment_by_account_id(account_id)
    @cbv_flow.additional_information[account_id] || { comment: nil, updated_at: nil }
  end

  def prevent_back_after_complete
    response.headers["Cache-Control"] = "no-cache, no-store, max-age=0, must-revalidate"
    response.headers["Pragma"] = "no-cache"
    response.headers["Expires"] = "#{1.year.ago}"
  end

  def capture_page_view
    event_logger.track(TrackEvent::CbvPageView, request, {
      time: Time.now.to_i,
      cbv_flow_id: @cbv_flow&.id,
      invitation_id: @cbv_flow&.cbv_flow_invitation_id,
      cbv_applicant_id: @cbv_flow&.cbv_applicant_id,
      client_agency_id: @cbv_flow&.client_agency_id,
      device_id: @cbv_flow&.device_id,
      path: request.path
    })
  end

  def track_timeout_event
    event_logger.track(TrackEvent::ApplicantTimedOut, request, {
      time: Time.now.to_i,
      client_agency_id: current_agency&.id
    })
  end

  def track_deeplink_without_cookie_event
    event_logger.track(TrackEvent::ApplicantAccessedFlowWithoutCookie, request, {
      time: Time.now.to_i,
      client_agency_id: current_agency&.id
    })
  end

  def track_expired_event(invitation)
    event_logger.track(TrackEvent::ApplicantAccessedExpiredLinkPage, request, {
      invitation_id: invitation.id,
      cbv_applicant_id: invitation.cbv_applicant_id,
      client_agency_id: current_agency&.id,
      time: Time.now.to_i
    })
  end

  def track_invitation_clicked_event(invitation, cbv_flow)
    event_logger.track(TrackEvent::ApplicantClickedCBVInvitationLink, request, {
      time: Time.now.to_i,
      invitation_id: invitation.id,
      cbv_flow_id: cbv_flow.id,
      cbv_applicant_id: cbv_flow.cbv_applicant_id,
      client_agency_id: current_agency&.id,
      device_id: cbv_flow.device_id,
      seconds_since_invitation: (Time.now - invitation.created_at).to_i,
      household_member_count: count_unique_members(invitation),
      completed_reports_count: invitation.cbv_flows.completed.count,
      flows_started_count: invitation.cbv_flows.count,
      origin: session[:cbv_origin],
      generic: cbv_flow.generic,
      auto_created_invitation: invitation.auto_created
    })
  end

  def count_unique_members(invitation)
    return 1 if invitation.cbv_applicant.income_changes.blank?

    invitation.cbv_applicant.income_changes.map { |income_change| income_change.with_indifferent_access[:member_name] }.uniq.count
  end

  def reset_cbv_session!
    session[:cbv_flow_id] = nil
  end

  # full page loads update the timer for determining end, nothing else does
  # otherwise frame updates and sync events would reset the timer
  def record_cbv_activity
    session[:last_seen] = Time.current.to_i if @cbv_flow && full_page_request?
  end

  def full_page_request?
    request.get? &&
      request.format.html? &&
      !turbo_frame_request? &&
      !prefetch_request?
  end

  # Turbofarme oddity
  def prefetch_request?
    [ request.headers["X-Sec-Purpose"], request.headers["Sec-Purpose"] ].any? { |purpose| purpose.to_s.include?("prefetch") }
  end
end
