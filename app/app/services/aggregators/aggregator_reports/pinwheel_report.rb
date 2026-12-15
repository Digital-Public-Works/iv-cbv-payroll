module Aggregators::AggregatorReports
  class PinwheelReport < AggregatorReport
    include Aggregators::ResponseObjects
    include ActiveModel::Validations

    attr_accessor :pinwheel_service

    validates_with Aggregators::Validators::UsefulReportValidator, on: :useful_report

    def initialize(pinwheel_service: nil, log_paystub_hours: false, **params)
      super(**params)
      @pinwheel_service = pinwheel_service
      @log_paystub_hours = log_paystub_hours
    end

    private

    def fetch_report_data_for_account(account)
      @identities.append(fetch_identity(account_id: account.aggregator_account_id))
      @employments.append(fetch_employment(account_id: account.aggregator_account_id))

      if account.job_succeeded?("income")
        @incomes.append(fetch_income(account_id: account.aggregator_account_id))
      end

      paystubs_json = @pinwheel_service.fetch_paystubs_api(
        account_id: account.aggregator_account_id,
        from_pay_date: from_date,
        to_pay_date: to_date
      )

      @paystubs.append(*transform_paystubs(paystubs_json, payroll_account: account))
      @gigs.append(*fetch_gigs(account_id: account.aggregator_account_id))
    end

    def fetch_account(account_id:)
      account_json = @pinwheel_service.fetch_account(account_id: account_id)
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

    def transform_paystubs(paystubs_json, payroll_account: nil)
      # Only look up the applicant when the hours events will actually be sent.
      cbv_applicant_id = payroll_account&.cbv_flow&.cbv_applicant_id if @log_paystub_hours
      paystubs_json["data"].map do |paystub_json|
        Paystub.from_pinwheel(paystub_json, log_hours_to_mixpanel: @log_paystub_hours, cbv_applicant_id: cbv_applicant_id)
      end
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
