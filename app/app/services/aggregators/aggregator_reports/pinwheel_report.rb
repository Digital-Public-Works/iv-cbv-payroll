module Aggregators::AggregatorReports
  class PinwheelReport < AggregatorReport
    include ActiveModel::Validations
    include ActiveModel::Validations::Callbacks
    include Warnable

    class NoValidAccountsError < StandardError; end

    attr_accessor :pinwheel_service

    validates_with Aggregators::Validators::UsefulReportValidator, on: :useful_report

    def initialize(pinwheel_service: nil, **params)
      super(**params)
      @pinwheel_service = pinwheel_service
      @assumes_account_only_maps_to_one_employment = true
    end

    def fetch
      return false unless is_ready_to_fetch?

      discard_accounts_missing_in_aggregator
      raise NoValidAccountsError, "All Pinwheel accounts have been removed or disconnected" if @payroll_accounts.empty?
      fetch_report_data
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

      account_json = @pinwheel_service.fetch_account_api(account_id: payroll_account.aggregator_account_id)
      # Keep the response so fetch_report_data_for_account doesn't request it again.
      prefetched_accounts[payroll_account.aggregator_account_id] = account_json
      !account_json.dig("data", "connection") && account_json.dig("data", "monitoring_status").in?(PINWHEEL_ACCOUNT_STATUS_QUESTIONABLE_STATES)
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
      @identities.append(fetch_identity(account_id: account.aggregator_account_id))
      @employments.append(fetch_employment(account_id: account.aggregator_account_id))

      if account.job_succeeded?("income")
        @incomes.append(fetch_income(account_id: account.aggregator_account_id))
      end

      @paystubs.append(*fetch_paystubs(account_id: account.aggregator_account_id))
      @gigs.append(*fetch_gigs(account_id: account.aggregator_account_id))
      check_paystub_volume(@paystubs.count { |ps| ps.account_id == account.aggregator_account_id }, account)
      if self.has_warnings?
        NewRelic::EventLogger.track(TrackEvent::PinwheelDataUnexpectedHours, {
          time: Time.current.to_i,
          cbv_flow_id: account&.cbv_flow_id,
          warnings: self.warnings.full_messages.join(", ")
        })
      end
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

    def fetch_paystubs(account_id:)
      json = @pinwheel_service.fetch_paystubs_api(
        account_id: account_id,
        from_pay_date: from_date,
        to_pay_date: to_date
      )
      check_hours(json)
      valid_paystubs_json = json["data"].select do |ps|
        ps["earnings"]&.all? { |gp| valid_hours_value?(gp["hours"]) }
      end
      valid_paystubs_json.map { |paystub_json| Aggregators::ResponseObjects::Paystub.from_pinwheel(paystub_json) }
    end

    def fetch_gigs(account_id:)
      gigs_json = @pinwheel_service.fetch_shifts_api(account_id: account_id)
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
