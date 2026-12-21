class CbvFlowToJson
  include ReportViewHelper

  PAY_FREQUENCY_MAP = {
    "biweekly" => "BIWEEKLY",
    "semimonthly" => "SEMIMONTHLY",
    "annual" => "ANNUALLY",
    "weekly" => "WEEKLY",
    "monthly" => "MONTHLY",
    "semiweekly" => "SEMIWEEKLY",
    "daily" => "DAILY",
    "hourly" => "HOURLY",
    "variable" => "VARIABLE",
    "quarterly" => "QUARTERLY"
  }.freeze

  COMPENSATION_UNIT_MAP = {
    "per_hour" => "HOURLY",
    "per_week" => "WEEKLY",
    "per_month" => "MONTHLY",
    "per_year" => "ANNUAL",
    "salary" => "SALARY",
    "hourly" => "HOURLY",
    "weekly" => "WEEKLY",
    "monthly" => "MONTHLY",
    "annual" => "ANNUAL"
  }.freeze

  DEDUCTION_TYPE_MAP = {
    "pre_tax" => "PRETAX",
    "post_tax" => "POSTTAX",
    "unknown" => "UNKNOWN"
  }.freeze

  EMPLOYMENT_STATUSES = %w[EMPLOYED ACTIVE INACTIVE TERMINATED].freeze
  ISO_DATE_PREFIX = /\A\d{4}-\d{2}-\d{2}(?=\z|[T ])/
  DEFAULT_ADDRESS_COUNTRY = "USA"
  ACCOUNT_LAST_FOUR = /\A\d{4}\z/
  MASKED_SSN = /\AXXX-XX-\d{4}\z/
  FULL_SSN = /\A(\d{3})-?(\d{2})-?(\d{4})\z/

  MONTH_ABBREVIATIONS = {
    1 => "JAN", 2 => "FEB", 3 => "MAR", 4 => "APR",
    5 => "MAY", 6 => "JUN", 7 => "JUL", 8 => "AUG",
    9 => "SEP", 10 => "OCT", 11 => "NOV", 12 => "DEC"
  }.freeze

  def initialize(cbv_flow, current_agency, aggregator_report)
    @cbv_flow = cbv_flow
    @current_agency = current_agency
    @aggregator_report = aggregator_report
  end

  def to_h
    {
      report_metadata: build_report_metadata,
      client_information: build_client_information,
      employment_records: build_employment_records,
      paystub_images_included: @aggregator_report.paystub_images_included?(@current_agency),
      attachments: build_attachments
    }.compact
  end

  private

  def build_attachments
    return nil unless @current_agency.include_paystubs

    stem = TransmissionFilename.stem(@cbv_flow, @current_agency)
    {
      report_filename: "#{stem}.pdf",
      paystubs_filename: "#{stem}_paystubs.pdf"
    }
  end

  def build_report_metadata
    {
      confirmation_code: @cbv_flow.confirmation_code,
      filenames: build_filenames,
      report_date_range: {
        start_date: @aggregator_report.from_date.strftime("%Y-%m-%d"),
        end_date: @aggregator_report.to_date.strftime("%Y-%m-%d")
      },
      consent_timestamp_utc: @cbv_flow.consented_to_authorized_use_at&.utc&.iso8601
    }
  end

  # Build a hash of the filenames the partner should expect on the
  # partner's file transmitters (SFTP and/or S3).
  # Non-file transmitters (webhook, shared_email, json) are ignored.
  def build_filenames
    transmission_configs = @cbv_flow.cbv_flow_transmissions.to_h { |t| [ t.method_type.to_sym, t.configuration ] }

    @current_agency.transmission_methods.each_with_object({}) do |entry, hash|
      method = entry.method.to_sym
      next unless TransmissionFilename.file_method?(method)

      # A blank stored configuration (the column default) records nothing, so use the partner's
      configuration = transmission_configs[method].presence || entry.configuration
      remote_directory = TransmissionFilename.remote_directory_from_config(method_type: method, configuration: configuration)
      hash[method] = TransmissionFilename.full_path(
        cbv_flow: @cbv_flow,
        agency: @current_agency,
        method_type: method,
        remote_directory: remote_directory,
        encrypted: TransmissionFilename.encrypted?(method_type: method, configuration: configuration)
      )
    end
  end

  def build_client_information
    # get all configured agency custom attribute properties
    custom_attributes = CbvApplicant.build_custom_attributes(@current_agency.id) do |attr|
      @cbv_flow.cbv_applicant.public_send(attr)
    end

    custom_attributes.merge(
      additional_jobs_to_report: @cbv_flow.has_other_jobs
    )
  end

  def build_employment_records
    monthly_summaries = @aggregator_report.summarize_by_month

    @aggregator_report.summarize_by_employer.map do |account_id, summary|
      build_employment_record(account_id, summary, monthly_summaries[account_id] || {})
    end
  end

  def build_employment_record(account_id, summary, account_monthly_summaries)
    employment = summary[:employment]
    identity = summary[:identity]
    income = summary[:income]
    employment_type = employment&.employment_type.to_s.upcase

    record = {
      employment_type: employment_type,
      employer_information: {
        employer_name: employment&.employer_name,
        employer_phone: employment&.employer_phone_number&.to_s.presence,
        employer_address: employer_address_for(employment)
      },
      employment_status: contract_employment_status(employment&.status),
      employment_start_date: contract_date(employment&.start_date),
      employment_end_date: contract_date(employment&.termination_date),
      employee_information: {
        first_name: identity&.first_name,
        last_name: identity&.last_name,
        full_name: identity&.full_name,
        ssn: contract_ssn(computed_ssn(account_id, identity))
      },
      pay_frequency: PAY_FREQUENCY_MAP[income&.pay_frequency],
      base_compensation: {
        rate: cents_to_dollars(income&.compensation_amount),
        interval: COMPENSATION_UNIT_MAP[income&.compensation_unit]
      }
    }

    if employment_type == "W2"
      record[:w2_monthly_summaries] = build_w2_monthly_summaries(account_monthly_summaries)
      record[:w2_payments] = build_w2_payments(summary[:paystubs] || [])
      record[:gig_monthly_summaries] = nil
      record[:gig_payments] = nil
    elsif employment_type == "GIG"
      record[:gig_monthly_summaries] = build_gig_monthly_summaries(account_monthly_summaries)
      record[:gig_payments] = build_gig_payments(summary[:gigs] || [])
      record[:w2_monthly_summaries] = nil
      record[:w2_payments] = nil
    end

    record
  end

  def employer_address_for(employment)
    parts = employment&.employer_address_parts
    return nil unless parts.is_a?(Hash)

    address = Aggregators::ResponseObjects::EMPLOYER_ADDRESS_PARTS.to_h do |part|
      value = parts[part]
      [ part.to_sym, (value.to_s.squish.presence if value.is_a?(String) || value.is_a?(Numeric)) ]
    end
    return nil if address.except(:country).values.none?

    address[:country] ||= DEFAULT_ADDRESS_COUNTRY
    address
  rescue StandardError => e
    NewRelic::Agent.notice_error(e, custom_params: { cbv_flow_id: @cbv_flow&.id, field: "employer_address" })
    nil
  end

  # ssn on identity is always masked, so don't go get the full one unless we know the provider has it
  # and the partner is configured to use it
  def computed_ssn(account_id, identity)
    return nil if identity.nil?
    return identity.ssn unless @current_agency&.include_full_ssn
    return identity.ssn unless @aggregator_report.full_ssn_available_for?(account_id)

    full_ssn = full_ssn_fetcher.fetch(
      account_id: account_id,
      cbv_flow_id: @cbv_flow.id,
      client_agency_id: @cbv_flow.client_agency_id
    )

    full_ssn || identity.ssn
  end

  def full_ssn_fetcher
    @full_ssn_fetcher ||= Aggregators::Argyle::FullSsnFetcher.new(
      argyle_service: @aggregator_report.argyle_service
    )
  end

  def build_w2_monthly_summaries(account_monthly_summaries)
    account_monthly_summaries.map do |month_string, month_data|
      month_date = Date.strptime(month_string, "%Y-%m")
      partial = month_data[:partial_month_range]

      {
        month: month_date.month,
        year: month_date.year.to_s,
        total_hours: contract_decimal(month_data[:total_w2_hours]),
        number_of_paychecks: month_data[:paystubs].size,
        gross_income: cents_to_dollars(month_data[:accrued_gross_earnings]),
        partial_month: partial&.dig(:is_partial_month) || false,
        partial_month_start: contract_date(partial&.dig(:included_range_start)),
        partial_month_end: contract_date(partial&.dig(:included_range_end))
      }
    end
  end

  def build_gig_monthly_summaries(account_monthly_summaries)
    account_monthly_summaries.map do |month_string, month_data|
      month_date = Date.strptime(month_string, "%Y-%m")

      {
        month: month_date.month,
        year: month_date.year.to_s,
        total_hours: contract_decimal(month_data[:total_gig_hours]),
        gross_earnings: cents_to_dollars(month_data[:accrued_gross_earnings]),
        mileage_expenses: [
          {
            miles: mileage_miles(month_data),
            rate: mileage_rate_dollars(month_date, month_data)
          }
        ]
      }
    end
  end

  def build_w2_payments(paystubs)
    paystubs.map do |paystub|
      {
        pay_date: contract_date(paystub.pay_date),
        pay_period: {
          start: contract_date(paystub.pay_period_start),
          end: contract_date(paystub.pay_period_end)
        },
        gross_pay: cents_to_dollars(paystub.gross_pay_amount) || 0,
        net_pay: cents_to_dollars(paystub.net_pay_amount) || 0,
        hours_worked: contract_decimal(paystub.hours),
        base_hours_paid: contract_decimal(paystub.hours),
        gross_pay_ytd: cents_to_dollars(paystub.gross_pay_ytd) || 0,
        gross_pay_line_items: build_earnings(paystub.earnings || []),
        deductions: build_deductions(paystub.deductions || []),
        direct_deposit_accounts: direct_deposit_accounts_for(paystub),
        payout_card_accounts: payout_card_accounts_for(paystub)
      }
    end
  end

  def direct_deposit_accounts_for(paystub)
    return [] unless @current_agency.include_direct_deposit_last_4

    account_last_fours(paystub.direct_deposit_accounts)
  end

  def payout_card_accounts_for(paystub)
    return [] unless @current_agency.include_direct_deposit_last_4

    account_last_fours(paystub.payout_card_accounts)
  end

  def account_last_fours(accounts)
    Array(accounts).map(&:to_s).grep(ACCOUNT_LAST_FOUR)
  end

  # pay_date and amount are required. A gig with no end date (e.g. cancelled) or no
  # pay is left out; the monthly summaries, grouped by end date, leave it out too.
  def build_gig_payments(gigs)
    gigs.filter_map do |gig|
      pay_date = contract_date(gig.end_date)
      next if pay_date.nil? || gig.compensation_amount.nil?

      {
        pay_date: pay_date,
        amount: cents_to_dollars(gig.compensation_amount)
      }
    end
  end

  def build_earnings(earnings)
    earnings.filter { |earning| earning.amount.present? }.map do |earning|
      {
        name: earning.name,
        amount: cents_to_dollars(earning.amount)
      }
    end
  end

  # amount is required, so a deduction line with no amount is left out (as earnings are)
  def build_deductions(deductions)
    deductions.filter { |deduction| deduction.amount.present? }.map do |deduction|
      {
        name: deduction.category,
        amount: cents_to_dollars(deduction.amount),
        type: DEDUCTION_TYPE_MAP[deduction.try(:tax)] || "UNKNOWN"
      }
    end
  end

  # `null` if no value is provided
  def mileage_miles(month_data)
    return nil if Array(month_data[:gigs]).none? { |gig| gig.mileage.present? }

    contract_decimal(month_data[:total_mileage])
  end

  def mileage_rate_dollars(month_date, month_data)
    return nil if month_data[:gigs].blank?

    (federal_cents_per_mile(month_date.year, month_date.month).to_f / 100).round(3)
  end

  def cents_to_dollars(amount)
    return nil if amount.nil?
    (amount.to_f / 100).round(2)
  end

  # these helpers make sure what we send matches our contract, or we send null where valid
  def contract_date(value)
    return value.strftime("%Y-%m-%d") if value.respond_to?(:strftime)

    date = value.to_s[ISO_DATE_PREFIX]
    date if date && Date.valid_date?(*date.split("-").map(&:to_i))
  end

  def contract_decimal(value)
    Float(value, exception: false)&.round(2)
  end

  def contract_employment_status(status)
    status = status.to_s.upcase
    status if EMPLOYMENT_STATUSES.include?(status)
  end

  # "XXX-XX-1234" masked, or "123-45-6789" when the partner has the full SSN enabled
  def contract_ssn(ssn)
    ssn = ssn.to_s.strip
    return ssn if MASKED_SSN.match?(ssn)

    match = FULL_SSN.match(ssn)
    match && match.captures.join("-")
  end
end
