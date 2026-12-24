class Webhooks::Pinwheel::EventsController < ApplicationController
  include ApplicationHelper

  before_action :set_cbv_flow, :set_pinwheel, :authorize_webhook
  after_action :process_webhook_event
  skip_before_action :verify_authenticity_token

  # To prevent timing attacks, we attempt to verify the webhook signature
  # using a same-length dummy key even if the `end_user_id` does not match a
  # valid `cbv_flow`.
  DUMMY_API_KEY = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"

  def create
    payload = params["payload"]

    # account for resends
    previous = previously_received(params["event_id"])
    if previous
      @payroll_account = previous.payroll_account
      return
    end

    if payload["account_id"].blank?
      Rails.logger.info "Ignoring Pinwheel webhook #{params["event"]} with no account_id"
      return
    end

    @payroll_account = find_or_create_payroll_account(payload)
    return if @payroll_account.nil?

    @webhook_event = WebhookEvent.create!(
      payroll_account: @payroll_account,
      event_name: params["event"],
      event_outcome: payload["outcome"],
      aggregator_event_id: params["event_id"],
      sync_status: params.dig("payload", "params", "sync_status"),
      item_count: params.dig("payload", "params", "count")
    )
  rescue ActiveRecord::RecordNotUnique
    # same event arrived more than once, already recorded
    @webhook_event = nil
  end

  private

  def authorize_webhook
    signature = request.headers["X-Pinwheel-Signature"]
    timestamp = request.headers["X-Timestamp"]

    digest = @pinwheel.generate_signature_digest(timestamp, request.raw_post)
    unless @pinwheel.verify_signature(signature, digest)
      render json: { error: "Invalid signature" }, status: :unauthorized
    end
  end

  def set_cbv_flow
    @cbv_flow = CbvFlow.find_by_end_user_id(params["payload"]["end_user_id"])

    unless @cbv_flow
      Rails.logger.info "Unable to find CbvFlow for end_user_id: #{params["payload"]["end_user_id"]}"
      render json: { status: "ok" }
    end
  end

  def set_pinwheel
    @pinwheel = @cbv_flow.present? ? pinwheel_for(@cbv_flow) : Aggregators::Sdk::PinwheelService.new("sandbox", DUMMY_API_KEY)
  end

  def previously_received(event_id)
    WebhookEvent.find_by(aggregator_event_id: event_id) if event_id.present?
  end

  # event order is not promised, if something other than account.added shows up we need to look up platform
  def find_or_create_payroll_account(payload)
    scope = @cbv_flow.payroll_accounts.where(type: :pinwheel, aggregator_account_id: payload["account_id"])
    existing = scope.first
    return existing if existing

    # get the platform value if events arrive in an odd order
    platform_id = payload["platform_id"].presence ||
      @pinwheel.fetch_account(account_id: payload["account_id"])["data"]["platform_id"]
    supported_jobs = get_supported_jobs(platform_id)

    # make sure a race condition doesn't create it twice
    @cbv_flow.with_lock do
      scope.first || scope.create!(synchronization_status: :in_progress, supported_jobs: supported_jobs)
    end
  end

  def get_supported_jobs(platform_id)
    @pinwheel.fetch_platform(platform_id)["data"]["supported_jobs"]
  end

  def process_webhook_event
    return if @payroll_account.nil?

    if params["event"] == "account.added"
      track_account_added if @webhook_event
    else
      finish_sync_once
    end
  end

  def track_account_added
    without_failing_the_request do
      event_logger.track(TrackEvent::ApplicantCreatedPinwheelAccount, request, {
        time: Time.current.to_i,
        cbv_applicant_id: @cbv_flow.cbv_applicant_id,
        cbv_flow_id: @cbv_flow.id,
        client_agency_id: @cbv_flow.client_agency_id,
        device_id: @cbv_flow.device_id,
        invitation_id: @cbv_flow.cbv_flow_invitation_id,
        platform_name: params["payload"]["platform_name"]
      })
    end
  end

  def without_failing_the_request
    yield
  rescue => ex
    raise ex unless Rails.env.production?

    NewRelic::Agent.notice_error(ex)
    Rails.logger.error "Unable to process webhook event (in #{self.class.name}): #{ex}"
  end

  # once we have enough data, finich the sync. Any further webhooks are ignored.
  def finish_sync_once
    return if sync_finished?
    return unless @payroll_account.has_fully_synced?

    report = Aggregators::AggregatorReports::PinwheelReport.new(
      payroll_accounts: [ @payroll_account ],
      pinwheel_service: @pinwheel,
      log_paystub_hours: true,
      days_to_fetch_for_w2: agency_config[@cbv_flow.client_agency_id].pay_income_days[:w2],
      days_to_fetch_for_gig: agency_config[@cbv_flow.client_agency_id].pay_income_days[:gig]
    )
    report.fetch

    return unless save_sync_result(report)

    prefill_applicant_attributes(@payroll_account, report)
    without_failing_the_request { track_finished_sync(report) }
  rescue Aggregators::AggregatorReports::AggregatorReport::NoValidAccountsError => ex
    # the account is gone from Pinwheel, so sending the event again won't help
    Rails.logger.info "Not finishing Pinwheel sync for payroll_account #{@payroll_account.id}: #{ex.message}"
  end

  def sync_finished?
    @payroll_account.sync_succeeded? || @payroll_account.sync_failed?
  end

  # true if this request saved the result. lock only covers the save, not the report fetch.
  def save_sync_result(report)
    @payroll_account.with_lock do
      next false if sync_finished?

      # sync is over: save whether it succeeded and whether the report is useful
      # in one update, deciding the verdict first so an error leaves neither saved.
      @payroll_account.update(
        synchronization_status: @payroll_account.necessary_jobs_succeeded? ? :succeeded : :failed,
        report_status: decide_report_status(report)
      )
    end
  end

  def track_finished_sync(report)
    paystub_hours = report.paystubs.filter_map(&:hours).map(&:to_f)
    paystub_gross_pay_amounts = report.paystubs.filter_map(&:gross_pay_amount)

    event_logger.track(TrackEvent::ApplicantFinishedPinwheelSync, request, {
      time: Time.current.to_i,
      cbv_applicant_id: @cbv_flow.cbv_applicant_id,
      cbv_flow_id: @cbv_flow.id,
      client_agency_id: @cbv_flow.client_agency_id,
      device_id: @cbv_flow.device_id,
      invitation_id: @cbv_flow.cbv_flow_invitation_id,
      pinwheel_environment: agency_config[@cbv_flow.client_agency_id].pinwheel_environment,
      sync_duration_seconds: Time.current - @payroll_account.created_at,

      # #####################################################################
      # Add attributes to track provider data quality.
      #
      # **Important Note**: We do not send PII to our analytics platforms!
      # As such, any field here that deals with PII should coerce it into a
      # boolean (with `#present?`) or perform a function to anonymize the
      # value (like `length`) before sending it to the event logger.
      # #####################################################################

      # Identity fields
      identity_success: @payroll_account.job_succeeded?("identity"),
      identity_supported: @payroll_account.supported_jobs.include?("identity"),
      identity_count: report.identities.length,
      identity_full_name_present: report.identities.first&.full_name&.present?,
      identity_full_name_length: report.identities.first&.full_name&.length,
      identity_date_of_birth_present: report.identities.first&.date_of_birth.present?,
      identity_ssn_present: report.identities.first&.ssn.present?,
      identity_emails_count: report.identities.sum { |i| i.emails.length },
      identity_phone_numbers_count: report.identities.sum { |i| i.phone_numbers.length },
      identity_zip_code: report.identities.first&.zip_code,
      identity_age_range: get_age_range(report.identities.first&.date_of_birth),
      identity_account_id: report.identities.first&.account_id,

      # Income fields
      income_success: @payroll_account.job_succeeded?("income"),
      income_supported: @payroll_account.supported_jobs.include?("income"),
      income_compensation_amount_present: report.incomes.first&.compensation_amount.present?,
      income_compensation_unit_present: report.incomes.first&.compensation_unit.present?,
      income_pay_frequency_present: report.incomes.first&.pay_frequency.present?,
      income_pay_frequency: report.incomes.first&.pay_frequency,

      # Paystubs fields
      paystubs_success: @payroll_account.job_succeeded?("paystubs"),
      paystubs_supported: @payroll_account.supported_jobs.include?("paystubs"),
      paystubs_count: report.paystubs.length,
      paystubs_deductions_count: report.paystubs.sum { |p| p.deductions.length },
      paystubs_hours_average: paystub_hours.sum.to_f / paystub_hours.length,
      paystubs_hours_by_earning_category_count: report.paystubs.sum { |p| p.hours_by_earning_category.length },
      paystubs_hours_max: paystub_hours.max,
      paystubs_hours_median: paystub_hours.sort[paystub_hours.length / 2],
      paystubs_hours_min: paystub_hours.min,
      paystubs_hours_present: report.paystubs.first&.hours.present?,
      paystubs_earnings_count: report.paystubs.sum { |p| p.earnings.length },
      paystubs_earnings_with_hours_count: report.paystubs.sum { |p| p.earnings.count { |e| e.hours.present? } },
      paystubs_earnings_category_salary_count: report.paystubs.sum { |p| p.earnings.count { |e| e.category == "salary" } },
      paystubs_earnings_category_bonus_count: report.paystubs.sum { |p| p.earnings.count { |e| e.category == "bonus" } },
      paystubs_earnings_category_overtime_count: report.paystubs.sum { |p| p.earnings.count { |e| e.category == "overtime" } },
      paystubs_gross_pay_amounts_max: paystub_gross_pay_amounts.max,
      paystubs_gross_pay_amounts_median: paystub_gross_pay_amounts.sort[paystub_gross_pay_amounts.length / 2],
      paystubs_gross_pay_amounts_average: paystub_gross_pay_amounts.sum.to_f / paystub_gross_pay_amounts.length,
      paystubs_gross_pay_amounts_min: paystub_gross_pay_amounts.min,
      paystubs_days_since_last_pay_date: report.days_since_last_paydate,

      # Employment fields
      employment_success: @payroll_account.job_succeeded?("employment"),
      employment_supported: @payroll_account.supported_jobs.include?("employment"),
      employment_count: report.employments.length,
      employment_status: report.employments.first&.status,
      employment_employer_name: report.employments.first&.employer_name,
      employment_account_source: report.employments.first&.account_source,
      employment_employer_id: report.employments.first&.employer_id,
      employment_employer_address_present: report.employments.first&.employer_address&.present?,
      employment_employer_phone_number_present: report.employments.first&.employer_name&.present?,
      employment_start_date: report.employments.first&.start_date,
      employment_termination_date: report.employments.first&.termination_date,
      employment_type: report.employments.first&.employment_type&.to_s,
      employment_type_w2_count: report.employments.count { |e| e.employment_type == :w2 },
      employment_type_gig_count: report.employments.count { |e| e.employment_type == :gig },

      # Shifts fields
      gigs_success: @payroll_account.job_succeeded?("shifts"),
      gigs_supported: @payroll_account.supported_jobs.include?("shifts"),
      gigs_count: report.gigs.length,
      gigs_pay_present_count: report.gigs.count { |g| g.compensation_amount.present? },
      gigs_start_date_present_count: report.gigs.count { |g| g.start_date.present? },
      gigs_type_delivery_count: report.gigs.count { |g| g.gig_type == "delivery" },
      gigs_type_other_count: report.gigs.count { |g| g.gig_type == "other" },
      gigs_type_rideshare_count: report.gigs.count { |g| g.gig_type == "rideshare" },
      gigs_type_shift_count: report.gigs.count { |g| g.gig_type == "shift" }
    })
  end

  # a failed sync has no report worth judging. If we still need to collect user
  # data (per partner configuration), leave the verdict for after that step;
  # otherwise decide whether it is useful now.
  def decide_report_status(report)
    return :not_useful unless @payroll_account.necessary_jobs_succeeded?
    return @payroll_account.report_status if applicant_information_outstanding?

    validate_useful_report_requirements(report) ? :useful : :not_useful
  end

  # attempt to fill applicant attributes if they are present in the response from payroll provider
  def prefill_applicant_attributes(payroll_account, report)
    identities = Aggregators::SyncedIdentities
      .new(@cbv_flow, already_fetched: { payroll_account.id => report.identities })
      .call
    return if identities.empty?

    Aggregators::ApplicantPrefill.new(@cbv_flow, identities).call
  rescue StandardError => e
    Rails.logger.error("Applicant prefill failed for cbv_flow #{@cbv_flow.id}: #{e.message}")
    NewRelic::Agent.notice_error(e)
  end

  def applicant_information_outstanding?
    return false if @cbv_flow.applicant_information_completed?

    @cbv_flow.cbv_applicant.fields_to_collect_for(PartnerAttributeUsage::APPLICANT_INPUT_PAGE).any?
  end

  def validate_useful_report_requirements(report)
    begin
      # Track all the attempts so that we can alert on % that fail
      NewRelic::EventLogger.track(TrackEvent::ApplicantReportAttemptedUsefulRequirements, {
        time: Time.current.to_i,
        cbv_applicant_id: @cbv_flow&.cbv_applicant_id,
        cbv_flow_id: @cbv_flow&.id,
        client_agency_id: @cbv_flow&.client_agency_id,
        device_id: @cbv_flow&.device_id,
        invitation_id: @cbv_flow&.cbv_flow_invitation_id
      })
    rescue => e
      Rails.logger.error "Failed to send New Relic notification: #{e}"
    end

    report_is_valid = report.valid?(:useful_report)
    if report_is_valid
      event_logger.track(TrackEvent::ApplicantReportMetUsefulRequirements, request,
        time: Time.current.to_i,
        cbv_applicant_id: @cbv_flow.cbv_applicant_id,
        cbv_flow_id: @cbv_flow.id,
        device_id: @cbv_flow.device_id,
        invitation_id: @cbv_flow.cbv_flow_invitation_id
      )
    else
      event_logger.track(TrackEvent::ApplicantReportFailedUsefulRequirements, request,
        time: Time.current.to_i,
        cbv_applicant_id: @cbv_flow.cbv_applicant_id,
        cbv_flow_id: @cbv_flow.id,
        device_id: @cbv_flow.device_id,
        invitation_id: @cbv_flow.cbv_flow_invitation_id,
        errors: report.errors.full_messages.join(", ")
      )

      NewRelic::EventLogger.track(TrackEvent::ApplicantReportFailedUsefulRequirements, {
        time: Time.current.to_i,
        cbv_applicant_id: @cbv_flow.cbv_applicant_id,
        cbv_flow_id: @cbv_flow.id,
        client_agency_id: @cbv_flow.client_agency_id,
        device_id: @cbv_flow.device_id,
        invitation_id: @cbv_flow.cbv_flow_invitation_id,
        errors: report.errors.full_messages.join(", ")
      })
    end
    report_is_valid
  end
end
