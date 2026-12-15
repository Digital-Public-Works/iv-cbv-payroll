module Aggregators::ResponseObjects
  PAYSTUB_FIELDS = %i[
    account_id
    id
    gross_pay_amount
    net_pay_amount
    gross_pay_ytd
    pay_period_start
    pay_period_end
    pay_date
    deductions
    hours_by_earning_category
    hours
    earnings
    employment_id
    implied_base_rate_in_dollars
    direct_deposit_accounts
    payout_card_accounts
    payroll_document_id
  ]

  Paystub = Struct.new(*PAYSTUB_FIELDS, keyword_init: true) do
    def self.from_pinwheel(response_body, log_hours_to_mixpanel: false, cbv_applicant_id: nil)
      if log_hours_to_mixpanel
        begin
          self.log_pinwheel_paystub_to_mixpanel(response_body, cbv_applicant_id: cbv_applicant_id)
        rescue => ex
          NewRelic::Agent.notice_error(ex)
          Rails.logger.error "Error logging pinwheel paystub to MixPanel: #{ex}"
        end
      end

      new(
        id: response_body["id"],
        account_id: response_body["account_id"],
        gross_pay_amount: response_body["gross_pay_amount"],
        net_pay_amount: response_body["net_pay_amount"],
        gross_pay_ytd: response_body["gross_pay_ytd"],
        pay_period_start: response_body["pay_period_start"],
        pay_period_end: response_body["pay_period_end"],
        pay_date: response_body["pay_date"],
        earnings: response_body["earnings"].map { |i| Earning.from_pinwheel(i) },
        hours: Aggregators::FormatMethods::Pinwheel.hours(response_body["earnings"]),
        hours_by_earning_category: Aggregators::FormatMethods::Pinwheel.hours_by_earning_category(response_body["earnings"]),
        deductions: response_body["deductions"].map do |deduction|
          OpenStruct.new(
            category: deduction["category"],
            tax: deduction["type"] || "unknown",
            amount: deduction["amount"],
          )
        end,
        employment_id: nil, # Not provided
        payroll_document_id: response_body.dig("document", "id")
      )
    end

    # hours mixpanel should only be logged a single time, 'true' is passed when it needs to be
    def self.from_argyle(response_body, log_hours_to_mixpanel: false, cbv_applicant_id: nil)
      if log_hours_to_mixpanel
        begin
          self.log_argyle_paystub_to_mixpanel(response_body, cbv_applicant_id: cbv_applicant_id)
        rescue => ex
          NewRelic::Agent.notice_error(ex)
          Rails.logger.error "Error logging paystub to MixPanel: #{ex}"
        end
      end

      new(
        id: response_body["id"],
        account_id: response_body["account"],
        gross_pay_amount: Aggregators::FormatMethods::Argyle.format_currency(response_body["gross_pay"]),
        net_pay_amount: Aggregators::FormatMethods::Argyle.format_currency(response_body["net_pay"]),
        gross_pay_ytd: Aggregators::FormatMethods::Argyle.format_currency(response_body["gross_pay_ytd"]),
        pay_period_start: Aggregators::FormatMethods::Argyle.format_date(response_body["paystub_period"]["start_date"]),
        pay_period_end: Aggregators::FormatMethods::Argyle.format_date(response_body["paystub_period"]["end_date"]),
        pay_date: Aggregators::FormatMethods::Argyle.format_date(response_body["paystub_date"]),
        earnings: response_body["gross_pay_list"].map { |i| Earning.from_argyle(i) },
        hours: Aggregators::FormatMethods::Argyle.hours_computed(response_body["hours"], response_body["gross_pay_list"]),
        hours_by_earning_category: Aggregators::FormatMethods::Argyle.hours_by_earning_category(response_body["gross_pay_list"]),
        deductions: response_body["deduction_list"].map do |deduction|
          OpenStruct.new(
            category: deduction["name"],
            tax: deduction["tax_classification"] || "unknown",
            amount: Aggregators::FormatMethods::Argyle.format_currency(deduction["amount"]),
          )
        end,
        employment_id: response_body["employment"],
        direct_deposit_accounts: Aggregators::FormatMethods::Argyle.direct_deposit_accounts(response_body["destinations"]),
        payout_card_accounts: Aggregators::FormatMethods::Argyle.payout_card_accounts(response_body["destinations"]),
        implied_base_rate_in_dollars: Aggregators::FormatMethods::Argyle.paystub_implied_base_rate_in_dollars(response_body),
        payroll_document_id: response_body["payroll_document"]
      )
    end

    def self.log_pinwheel_paystub_to_mixpanel(response_body, cbv_applicant_id: nil)
      gross_pay_total = response_body["earnings"]&.map { |item| item["hours"] || 0 }&.map(&:to_f)&.sum

      GenericEventTracker.new.track(TrackEvent::PinwheelPaystubHours, nil, {
        time: Time.now.to_i,
        cbv_applicant_id: cbv_applicant_id,
        gross_pay_sum: gross_pay_total
      })
    end

    # TODO: Tech Debt - this will need to be moved after PF-586 (https://app.asana.com/1/1210277703905441/project/1210563646012085/task/1213127420002904?focus=true)
    # is complete and we are operating on an internal model instead of regenerating the synthetic hours as part of the view
    def self.log_argyle_paystub_to_mixpanel(response_body, cbv_applicant_id: nil)
      gross_pay_total = response_body["gross_pay_list"]&.map { |item| item["hours"] || 0 }&.map(&:to_f)&.sum
      synthetic_total_hours = Aggregators::FormatMethods::Argyle.synthetic_hours(response_body["gross_pay_list"])

      GenericEventTracker.new.track(TrackEvent::ArgylePaystubHours, nil, {
        time: Time.now.to_i,
        cbv_applicant_id: cbv_applicant_id,
        argyle_total_hours: response_body["hours"],
        gross_pay_sum: gross_pay_total,
        synthetic_total_hours: synthetic_total_hours,
        argyle_total_hours_matches_synthetic:
          Aggregators::FormatMethods::Argyle.total_hours_match?(synthetic_total_hours, response_body["hours"]),
        argyle_hours_null: response_body["hours"].nil?
      })
    end

    alias_attribute :start, :pay_period_start
    alias_attribute :end, :pay_period_end
  end
end
