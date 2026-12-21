module Aggregators::AggregatorReports
  class PinwheelReport < AggregatorReport
    include Aggregators::ResponseObjects
    include ActiveModel::Validations
    include ActiveModel::Validations::Callbacks

    attr_accessor :pinwheel_service

    validates_with Aggregators::Validators::UsefulReportValidator, on: :useful_report

    def initialize(pinwheel_service: nil, log_paystub_hours: false, **params)
      super(**params)
      @pinwheel_service = pinwheel_service
      @log_paystub_hours = log_paystub_hours
    end

    def fetch
      return false unless is_ready_to_fetch?

      discard_accounts_missing_in_aggregator
      raise NoValidAccountsError, "All Pinwheel accounts have been removed or disconnected" if @payroll_accounts.empty?
      super
    end

    private

    def discard_accounts_missing_in_aggregator
      @payroll_accounts = @payroll_accounts.reject do |payroll_account|
        missing = account_missing?(payroll_account)
        if missing
          Rails.logger.info(
            "#{self.class.name}: discarding payroll_account #{payroll_account.id} " \
            "(aggregator_account_id=#{payroll_account.aggregator_account_id}) — no longer present/connected"
          )
          payroll_account.discard!
        end

        missing
      end
    end

    def prefetched_accounts
      @prefetched_accounts ||= {}
    end

    PINWHEEL_ACCOUNT_STATUS_QUESTIONABLE_STATES = %w[customer_disabled unavailable user_action_required]

    def account_missing?(payroll_account)
      return false unless payroll_account.is_a?(PayrollAccount::Pinwheel)

      account_json = @pinwheel_service.fetch_account(account_id: payroll_account.aggregator_account_id)
      # Keep the response so fetch_report_data_for_account doesn't request it again.
      prefetched_accounts[payroll_account.aggregator_account_id] = account_json
      !account_json.dig("data", "connected") && account_json.dig("data", "monitoring_status").in?(PINWHEEL_ACCOUNT_STATUS_QUESTIONABLE_STATES)
    rescue Faraday::ResourceNotFound
      true
    rescue => ex
      Rails.logger.warn(
        "PinwheelReport: pre-flight check failed for payroll_account #{payroll_account.id} " \
          "(aggregator_account_id=#{payroll_account.aggregator_account_id}): #{ex.class} #{ex.message}"
      )
      false
    end

    def check_hours(paystubs_raw_json)
      paystubs_raw_json["data"].each do |ps|
        all_gross_hours_valid = ps["earnings"]&.all? { |gp| valid_hours_value?(gp["hours"]) }
        if !all_gross_hours_valid
          self.warnings.add(:hours, "Invalid value received for hours (paystub: #{ps['id']})")
        end
      end
    end

    def fetch_report_data_for_account(account)
      account_id = account.aggregator_account_id
      @identities.append(fetch_identity(account_id: account_id))
      lookback_before_employment = @fetched_days
      employment = fetch_employment(account_id: account_id)
      @employments.append(employment)

      if account.job_succeeded?("income")
        @incomes.append(fetch_income(account_id: account_id))
      end

      # get shifts first to determine if it is gig work or not
      shifts_from = from_date
      gigs = fetch_gigs(account_id: account_id, from: shifts_from, to: to_date)
      case reclassify_from_shifts(employment, gigs, lookback_before_employment)
      when :gig
        # gig lookback reaches further back: add the shifts from the extra days
        gigs += fetch_gigs(account_id: account_id, from: from_date, to: shifts_from - 1.day) if from_date < shifts_from
      when :w2
        # back to the W2 lookback: drop the shifts from before it
        gigs = gigs.select { |gig| started_on_or_after?(gig, from_date) } if from_date > shifts_from
      end
      @gigs.append(*gigs)

      # don't log gig paystub hours, no value
      log_hours = @log_paystub_hours && employment&.employment_type != :gig
      paystubs = fetch_paystubs(account_id: account_id, payroll_account: account, log_hours: log_hours)
      @paystubs.append(*paystubs)
      check_paystub_volume(paystubs.size, account)
    end

    # Returns :gig or :w2 when the account was reclassified, otherwise nil.
    def reclassify_from_shifts(employment, gigs, lookback_before_employment)
      return if employment.nil?

      shift_types = gigs.map(&:gig_type)
      if employment.employment_type == :gig
        return unless Aggregators::FormatMethods::Pinwheel.w2_shift_types?(shift_types)

        employment.employment_type = :w2
        @fetched_days = lookback_before_employment
        :w2
      else
        return unless Aggregators::FormatMethods::Pinwheel.gig_shift_types?(shift_types)

        employment.employment_type = :gig
        @fetched_days = @days_to_fetch_for_gig
        :gig
      end
    end

    def started_on_or_after?(gig, date)
      start_date = Aggregators::FormatMethods::PayrollDate.parse(gig.start_date)
      start_date.present? && start_date >= date
    end

    def provider
      :pinwheel
    end

    def fetch_account(account_id:)
      account_json = prefetched_accounts[account_id] || @pinwheel_service.fetch_account(account_id: account_id)
      account_json["data"]
    end

    def fetch_platform(account_id:)
      # Note: the fetch_platform call is only for additional analytics, so it's OK to fail.
      begin
        account_body = fetch_account(account_id: account_id)
        platform_json = @pinwheel_service.fetch_platform(account_body["platform_id"])
        platform_json["data"]
      rescue StandardError => e
        Rails.logger.error "Failed to fetch platform: #{e.message}"
        nil
      end
    end

    def fetch_paystubs(account_id:, payroll_account: nil, log_hours: false)
      json = @pinwheel_service.fetch_paystubs_api(
        account_id: account_id,
        from_pay_date: from_date,
        to_pay_date: to_date
      )
      check_hours(json)
      # Only look up the applicant when the hours events will actually be sent.
      cbv_applicant_id = payroll_account&.cbv_flow&.cbv_applicant_id if log_hours
      json["data"].map do |paystub_json|
        Paystub.from_pinwheel(paystub_json, log_hours_to_mixpanel: log_hours, cbv_applicant_id: cbv_applicant_id)
      end
    end

    def fetch_gigs(account_id:, from:, to:)
      gigs_json = @pinwheel_service.fetch_shifts_api(
        account_id: account_id,
        from_start_date: from,
        to_start_date: to
      )
      gigs_json["data"].map { |gig_json| Aggregators::ResponseObjects::Gig.from_pinwheel(gig_json) }
    end

    def fetch_employment(account_id:)
      platform_body = fetch_platform(account_id: account_id)
      json = @pinwheel_service.fetch_employment_api(account_id: account_id)

      # Override the date range when fetching a gig job.
      if Aggregators::FormatMethods::Pinwheel.employment_type(json.dig("data", "employer_name")) == :gig
        @fetched_days = @days_to_fetch_for_gig
      end

      Aggregators::ResponseObjects::Employment.from_pinwheel(json["data"], platform_body)
    end

    def fetch_identity(account_id:)
      json = @pinwheel_service.fetch_identity_api(account_id: account_id)

      Aggregators::ResponseObjects::Identity.from_pinwheel(json["data"])
    end

    def fetch_income(account_id:)
      json = @pinwheel_service.fetch_income_api(account_id: account_id)

      Aggregators::ResponseObjects::Income.from_pinwheel(json["data"])
    end
  end
end
