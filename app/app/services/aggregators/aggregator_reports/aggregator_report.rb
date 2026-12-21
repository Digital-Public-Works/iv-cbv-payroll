# This is an abstract class that should be inherited by all aggregator report classes.
module Aggregators::AggregatorReports
  class AggregatorReport
    include Cbv::MonthlySummaryHelper
    include ActiveModel::Validations
    include ActiveModel::Validations::Callbacks
    include Warnable

    class NoValidAccountsError < StandardError; end
    class PaystubLimitExceededError < StandardError; end

    attr_accessor :fetched_days
    attr_reader :payroll_accounts, :identities, :incomes, :employments, :gigs, :paystubs

    # if any of the items are replaced, clear the cache of the previous copy of that data
    %i[payroll_accounts identities incomes employments gigs paystubs].each do |attribute|
      define_method(:"#{attribute}=") do |value|
        clear_account_report_cache
        instance_variable_set(:"@#{attribute}", value)
      end
    end

    def initialize(payroll_accounts: [], days_to_fetch_for_w2: nil, days_to_fetch_for_gig: nil)
      @payroll_accounts = payroll_accounts
      @identities = []
      @incomes = []
      @employments = []
      @paystubs = []
      @gigs = []
      @days_to_fetch_for_w2 = days_to_fetch_for_w2
      @days_to_fetch_for_gig = days_to_fetch_for_gig
      @fetched_days = days_to_fetch_for_w2
    end

    def fetch
      return false unless is_ready_to_fetch?
      report_data_fetched = fetch_report_data
      log_warnings if has_warnings?
      report_data_fetched
    end

    def log_warnings
      NewRelic::EventLogger.track(unexpected_hours_event_name, {
        time: Time.current.to_i,
        cbv_flow_id: payroll_accounts.first&.cbv_flow_id,
        client_agency_id: payroll_accounts.first&.cbv_flow&.client_agency_id,
        warnings: warnings.full_messages.join(", "),
        provider: provider
      })
    end

    def unexpected_hours_event_name
      case provider
      when :argyle
        TrackEvent::ArgyleDataUnexpectedHours
      when :pinwheel
        TrackEvent::PinwheelDataUnexpectedHours
      else
        raise NotImplementedError, "Subclasses must implement event name"
      end
    end

    def provider
      raise NotImplementedError, "Subclasses must implement #provider"
    end

    def is_ready_to_fetch?
      @payroll_accounts.all? do |payroll_account|
        payroll_account.has_fully_synced?
      end
    end

    def fetch_report_data
      clear_account_report_cache
      @payroll_accounts.each do |payroll_account|
        fetch_report_data_for_account(payroll_account)
      end
    rescue StandardError => e
      # Do not swallow the error. A transient aggregator failure here leaves the
      # data collections (@identities, @employments, etc.) partially populated,
      # but the webhook-derived flags in #summarize_by_employer still report
      # "succeeded".
      Rails.logger.error("Report Fetch Error: #{e.message}")
      raise
    end

    # cache per page so that we don't continually repull/reprocess argyle data
    def find_account_report(account_id)
      account_report_cache[account_id] ||= build_account_report(account_id)
    end

    def build_account_report(account_id)
      payroll_account = @payroll_accounts.find { |pa| pa.aggregator_account_id == account_id }
      assumes_one_to_one = payroll_account&.one_to_one_employment_mapping?

      account_employment = pick_employment(@employments, @paystubs, account_id)
      employment_filter = employment_filter_for(account_id, account_employment&.employment_matching_id, assumes_one_to_one)

      # Note that, once we filter by employment match, we do not yet have a good solution for displaying multiple
      # incomes or identities at this time. We just take the first.
      filtered_paystubs = @paystubs.filter(&employment_filter)

      # Accounts from a provider that maps one account to one employment (Pinwheel)
      # never carry an employment ID, so a blank one there is expected, not a data problem.
      null_employment_paystubs = @paystubs
        .select(&null_employment_filter)
        .reject { |paystub| one_to_one_account_ids.include?(paystub.account_id) }
      notify_flagged_paystubs(null_employment_paystubs)

      AccountReport.new(
        identity: @identities.filter(&employment_filter).first,
        income: @incomes.filter(&employment_filter).first,
        employment: account_employment,
        paystubs: filtered_paystubs,
        gigs: @gigs.find_all { |gig| gig.account_id == account_id }
      )
    end

    def notify_flagged_paystubs(paystubs_to_report)
      paystubs_to_report.each do |paystub|
        event_logger.track(TrackEvent::ApplicantPaystubHasNullEmploymentID, nil,
         time: Time.now.to_i,
         paystub_id: paystub&.id
        )
      end
    end

    def event_logger
      @event_logger ||= GenericEventTracker.new
    end

    def income_report
      {}.tap do |report|
        cbv_flow = payroll_accounts.first.cbv_flow
        current_agency = ClientAgencyConfig.instance[cbv_flow.client_agency_id]
        fetcher = full_ssn_fetcher_for(current_agency)

        report[:has_other_jobs] = payroll_accounts.first.cbv_flow.has_other_jobs
        report[:paystub_images_included] = paystub_images_included?(current_agency)
        report[:employments] = summarize_by_employer.map do |account_id, summary|
          {
            applicant_first_name: summary[:identity]&.first_name,
            applicant_last_name: summary[:identity]&.last_name,
            applicant_full_name: summary[:identity]&.full_name,
            applicant_ssn: computed_ssn(account_id, summary[:identity], current_agency, fetcher, cbv_flow),
            applicant_extra_comments: cbv_flow.additional_information["comment"],
            employer_name: summary[:employment].employer_name,
            employer_phone: summary[:employment].employer_phone_number,
            employer_address: summary[:employment]&.employer_address,
            employment_status: summary[:employment]&.status,
            employment_type: summary[:employment]&.employment_type,
            employment_start_date: summary[:employment]&.start_date,
            employment_end_date: summary[:employment]&.termination_date,
            pay_frequency: summary[:income]&.pay_frequency,
            compensation_amount: summary[:income]&.compensation_amount,
            compensation_unit: summary[:income]&.compensation_unit,
            paystubs: summary[:paystubs].map do |paystub|
              {
                pay_date: paystub.pay_date,
                pay_period_start: paystub.pay_period_start,
                pay_period_end: paystub.pay_period_end,
                pay_gross: paystub.gross_pay_amount,
                pay_gross_ytd: paystub.gross_pay_ytd,
                pay_net: paystub.net_pay_amount,
                hours_paid: paystub.hours,
                direct_deposit_accounts: direct_deposit_accounts_for(paystub, current_agency) || [],
                payout_card_accounts: payout_card_accounts_for(paystub, current_agency) || []
              }
            end
          }
        end
      end
    end

    # True when the partner has the pay stub images feature configured
    # (include_paystubs) AND at least one paystub across all employers has an
    # associated payroll document image. False when the feature is not
    # configured, or configured but no images were found.
    def paystub_images_included?(current_agency)
      return false unless current_agency&.include_paystubs

      summarize_by_employer.any? do |_account_id, summary|
        summary[:paystubs]&.any? { |paystub| paystub.payroll_document_id.present? }
      end
    end

    # Employer names split by whether the employer has at least one pay stub
    # image (an associated payroll document), preserving report order.
    # Returns { with: [names...], without: [names...] }.
    def employer_names_by_image_presence
      with = []
      without = []

      summarize_by_employer.each_value do |summary|
        name = summary[:employment]&.employer_name
        next if name.blank?

        has_image = summary[:paystubs]&.any? { |paystub| paystub.payroll_document_id.present? }
        (has_image ? with : without) << name
      end

      { with: with, without: without }
    end

    def summarize_by_employer
      @payroll_accounts.each_with_object({}) do |payroll_account, hash|
        account_id = payroll_account.aggregator_account_id
        account_report = find_account_report(account_id)
        has_income_data = payroll_account.job_succeeded?("income")
        has_employment_data = payroll_account.job_succeeded?("employment")
        has_identity_data = payroll_account.job_succeeded?("identity")
        has_paystubs_data = payroll_account.job_succeeded?("paystubs")
        hash[account_id] ||= {
          total: account_report.paystubs.sum { |paystub| paystub.gross_pay_amount || 0 },
          has_income_data: has_income_data,
          has_employment_data: has_employment_data,
          has_identity_data: has_identity_data,
          employment: has_employment_data ? account_report.employment : nil,
          income: has_income_data ? account_report.income : nil,
          identity: has_identity_data ? account_report.identity : nil,
          paystubs: has_paystubs_data ? account_report.paystubs : nil,
          gigs: account_report.gigs
        }
      end
    end

    # Set include_empty_months to also return a summary for each month with no paystubs or gigs
    # that falls between months that do have them, so that a report table doesn't silently skip a month.
    # include_empty_months allows us to reuse this logic for calls where output is intended for human
    # consumption (include_empty_months set to true) and for those callse where output is intended for
    # machines (using the default value).
    def summarize_by_month(from_date: nil, to_date: nil, include_empty_months: false)
      from_date = parse_date_safely(self.from_date) if from_date.nil?
      to_date = parse_date_safely(self.to_date) if to_date.nil?

      @payroll_accounts
        .each_with_object({}) do |payroll_account, hash|
        account_id = payroll_account.aggregator_account_id
        account_report = find_account_report(account_id)
        paystubs = account_report.paystubs
        gigs = account_report.gigs
        extracted_dates = extract_dates(paystubs, gigs)
        months = include_empty_months ? contiguous_months(extracted_dates) : unique_months(extracted_dates)

        # Group paystubs and gigs by month
        hash[account_id] ||= months.each_with_object({}) do |month, result|
          month_string = month.strftime("%Y-%m")
          month_beginning = month.beginning_of_month
          month_end = month.end_of_month

          paystubs_in_month = paystubs.select { |paystub| parse_date_safely(paystub.pay_date)&.between?(month_beginning, month_end) }
          gigs_in_month = gigs.select { |gig| parse_date_safely(gig.end_date)&.between?(month_beginning, month_end) }
          extracted_dates_in_month = extract_dates(paystubs_in_month, gigs_in_month)

          result[month_string] = {
            paystubs: paystubs_in_month,
            gigs: gigs_in_month,
            accrued_gross_earnings: paystubs_in_month.sum { |paystub| paystub.gross_pay_amount || 0 },
            total_gig_hours: gigs_in_month.sum { |gig| gig.hours || 0 },
            total_w2_hours: paystubs_in_month.sum { | paystub | paystub.hours.to_f },
            total_mileage: total_miles(gigs_in_month),
            partial_month_range: partial_month_details(month, extracted_dates_in_month, from_date, to_date)
          }
        end
      end
    end

    def total_miles(gigs)
      gigs.sum { |g| g.mileage || 0 }
    end

    def total_gross_income
      @paystubs.reduce(0) { |sum, paystub| sum + (paystub.gross_pay_amount || 0) }
    end

    def days_since_last_paydate
      latest_paystub_date = paystubs.filter_map { |paystub| Aggregators::FormatMethods::PayrollDate.parse(paystub.pay_date) }.max
      return nil if latest_paystub_date.nil?
      (Date.current - latest_paystub_date).to_i
    end

    def from_date
      @fetched_days.days.ago.to_date
    end

    def to_date
      # Use the CBV flow as the basis for the end of the report range, as it
      # reflects the actual time that the user was completing the flow (as
      # opposed to the invitation, which they could have been sitting on for
      # many days.)
      @payroll_accounts.first.cbv_flow.created_at.to_date
    end

    def fetched_days_for_account(account_id)
      account_employment = pick_employment(@employments, @paystubs, account_id)
      return @fetched_days unless account_employment

      case account_employment.employment_type
      when :gig
        @days_to_fetch_for_gig
      when :w2
        @days_to_fetch_for_w2
      else
        @fetched_days
      end
    end

    def base_pay_match
      # only include paystubs that would be shown on the report anyway, to avoid 'see paystubs below' when there are no paystubs shown
      paystubs_in_range = @paystubs.select { |paystub| parse_date_safely(paystub.pay_date)&.between?(from_date, to_date) }
      Argyle::BasePayRateConsistencyChecker.new(income: @incomes.first, paystubs: paystubs_in_range).match?
    end

    def max_paystubs_per_account
      Rails.application.config.max_paystubs_per_account
    end

    def valid_hours_value?(hours)
      hours.blank? || (-10_000..10_000).cover?(Float(hours, exception: false))
    end

    # argyle_service may be called later in the flow to get full SSN, which is populated late.
    # this needs to be here or that call will crash.
    # TODO: refactor so this report class doesn't know about argyle or pinwheel at all
    def argyle_service
      nil
    end

    # pinwheel doesn't have full SSN, it is always last 4 only
    def full_ssn_available_for?(account_id)
      @payroll_accounts.find { |pa| pa.aggregator_account_id == account_id }.is_a?(PayrollAccount::Argyle)
    end

    def check_paystub_volume(paystub_count, payroll_account)
      max_paystubs = max_paystubs_per_account
      return if max_paystubs.nil? || max_paystubs <= 0
      return if paystub_count < max_paystubs

      error = PaystubLimitExceededError.new(
        "Retrieved #{paystub_count} paystubs for account " \
        "#{payroll_account.aggregator_account_id}, reaching the max of #{max_paystubs} " \
        "(#{@fetched_days} lookback days)"
      )
      Rails.logger.error(error.message)
      NewRelic::Agent.notice_error(error, custom_params: {
        cbv_flow_id: payroll_account&.cbv_flow_id,
        aggregator_account_id: payroll_account.aggregator_account_id,
        paystub_count: paystub_count,
        max_paystubs: max_paystubs,
        lookback_days: @fetched_days
      })
    end

    private

    def account_report_cache
      @account_report_cache ||= {}
    end

    def clear_account_report_cache
      @account_report_cache = nil
    end

    def employment_filter_for(account_id, employment_matching_id, assumes_account_only_maps_to_one_employment)
      if assumes_account_only_maps_to_one_employment
        lambda do |item|
          item.account_id == account_id
        end
      else
        lambda do |item|
          item.account_id == account_id && item.employment_id == employment_matching_id
        end
      end
    end

    def one_to_one_account_ids
      @payroll_accounts.select(&:one_to_one_employment_mapping?).map(&:aggregator_account_id)
    end

    # TODO: Tech Debt - this should migrate to the forthcoming Data Quality Service.
    def null_employment_filter
      # Create a filter that selects any entities that have null employment_id.
      lambda do |item|
        item.employment_id.blank?
      end
    end

    def pick_employment(employments, paystubs, account_id)
      # In Argyle, the employments endpoint can return more than one employment.
      # This method chooses the employment we want to use. Later, we must filter related
      # data sets to make sure we're only using ones that match the employment ID we chose here.
      relevant_employments = employments.select { |e| e[:account_id] == account_id }
      if relevant_employments.empty?
        Rails.logger.error("No employments found that match account_id #{account_id}")
        return nil
      end

      # Pick the employment with the latest update when considering the start_date,
      # terminated_at, and any related paystub's pay_date properties.
      relevant_employments.max_by do |emp|
        relevant_paystubs = paystubs.select { |p| p[:employment_id] == emp.employment_matching_id }

        latest_pay_date = relevant_paystubs.map { |p| p[:pay_date] }.max

        dates = [
          emp[:start_date],
          emp[:termination_date],
          latest_pay_date
        ]

        dates.compact.max
      end
    end

    def full_ssn_fetcher_for(current_agency)
      return nil unless current_agency&.include_full_ssn
      return nil unless @payroll_accounts.any? { |pa| pa.is_a?(PayrollAccount::Argyle) }

      Aggregators::Argyle::FullSsnFetcher.new(argyle_service: argyle_service)
    end

    def computed_ssn(account_id, identity, current_agency, fetcher, cbv_flow)
      return nil if identity.nil?
      return identity.ssn unless current_agency&.include_full_ssn
      return identity.ssn unless fetcher.present?
      return identity.ssn unless full_ssn_available_for?(account_id)

      full_ssn = fetcher.fetch(
        account_id: account_id,
        cbv_flow_id: cbv_flow.id,
        client_agency_id: cbv_flow.client_agency_id
      )

      full_ssn || identity.ssn
    end

    def direct_deposit_accounts_for(paystub, current_agency)
      return [] unless current_agency&.include_direct_deposit_last_4

      paystub.direct_deposit_accounts || []
    end

    def payout_card_accounts_for(paystub, current_agency)
      return [] unless current_agency&.include_direct_deposit_last_4

      paystub.payout_card_accounts || []
    end
  end
end
