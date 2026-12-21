require "rails_helper"

# Checks the ReportSubmission payload against the webhook contract, using the
# reference implementation's own validator (spec/support/webhook_contract). A
# partner that validates strictly rejects the whole report on a single bad field,
# so every value a provider can give us has to come out in the contract's shape.
RSpec.describe CbvFlowToJson, "#to_h" do
  include ArgyleApiHelper
  include PinwheelApiHelper

  let(:cbv_flow) do
    create(:cbv_flow, :invited, consented_to_authorized_use_at: Time.current, confirmation_code: "CONTRACT1")
  end
  let(:transmission_methods) do
    [
      ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "sftp", configuration: { "path_prefix" => "inbox" }),
      ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "s3", configuration: { "public_key" => "KEY" }),
      ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "webhook", configuration: {})
    ]
  end
  # Every optional part of the payload is switched on, so all of it is checked
  let(:agency) do
    instance_double(ClientAgencyConfig::ClientAgency,
      id: "sandbox",
      timezone: "America/New_York",
      transmission_methods: transmission_methods,
      include_full_ssn: false,
      include_direct_deposit_last_4: true,
      include_paystubs: true
    )
  end

  before do
    allow(CbvApplicant).to receive(:valid_attributes_for_agency).with("sandbox").and_return([ "case_number" ])
  end

  # The payload as the partner receives it: serialized, then parsed
  def payload_for(report)
    JSON.parse(described_class.new(cbv_flow, agency, report).to_h.to_json)
  end

  def contract_errors(payload)
    IncomeReportValidator.new(payload).validate
  end

  # The contract's Decimal is a number with two decimal places. The mileage rate
  # is left out: it is sent with three (a half-cent federal rate).
  def numbers_with_more_than_two_decimals(value, path = "")
    case value
    when Hash then value.flat_map { |key, child| numbers_with_more_than_two_decimals(child, "#{path}.#{key}") }
    when Array then value.flat_map { |child| numbers_with_more_than_two_decimals(child, "#{path}[]") }
    when Float then (value.round(2) == value || path.end_with?("mileage_expenses[].rate")) ? [] : [ "#{path}=#{value}" ]
    else []
    end
  end

  def expect_contract_payload(payload)
    expect(contract_errors(payload)).to eq([])
    expect(numbers_with_more_than_two_decimals(payload)).to eq([])
  end

  describe "recorded Argyle responses" do
    def argyle_report_from(folder)
      load_json = ->(name) { File.exist?(argyle_fixture_path(folder, name)) ? argyle_load_relative_json_file(folder, name) : { "results" => [] } }
      identities = load_json.call("request_identity.json")
      payroll_account = create(:payroll_account, :argyle_fully_synced,
        cbv_flow: cbv_flow, aggregator_account_id: identities["results"].first["account"])
      service = Aggregators::Sdk::ArgyleService.new(:sandbox)
      allow(service).to receive_messages(
        fetch_identities_api: identities,
        fetch_paystubs_api: load_json.call("request_paystubs.json"),
        fetch_gigs_api: load_json.call("request_gigs.json"),
        fetch_account_api: load_json.call("request_account.json")
      )

      # a lookback long enough to take in every recorded paystub and gig
      report = Aggregators::AggregatorReports::ArgyleReport.new(
        payroll_accounts: [ payroll_account ], argyle_service: service, days_to_fetch_for_w2: 3650, days_to_fetch_for_gig: 3650
      )
      report.send(:fetch_report_data)
      report
    end

    # every recorded user that has an identity, i.e. a job to report
    def self.recorded_users
      Dir[Rails.root.join("spec/support/fixtures/argyle/*/request_identity.json")]
        .select { |file| JSON.parse(File.read(file))["results"].present? }
        .map { |file| File.basename(File.dirname(file)) }
        .sort
    end

    it "covers the recorded users" do
      expect(self.class.recorded_users.size).to be >= 20
    end

    recorded_users.each do |folder|
      it "matches the contract for #{folder}" do
        payload = payload_for(argyle_report_from(folder))

        expect(payload["employment_records"]).to be_present
        expect_contract_payload(payload)
      end
    end
  end

  describe "recorded Pinwheel responses" do
    let(:account_id) { "03e29160-f7e7-4a28-b2d8-813640e030d3" }
    let(:payroll_account) { create(:payroll_account, :pinwheel_fully_synced, cbv_flow: cbv_flow, aggregator_account_id: account_id) }

    def pinwheel_report_from(employment_file:, paystubs_file:)
      data = ->(name) { pinwheel_load_relative_json_file(name)["data"] }
      report = Aggregators::AggregatorReports::PinwheelReport.new(
        payroll_accounts: [ payroll_account ], pinwheel_service: nil, days_to_fetch_for_w2: 3650, days_to_fetch_for_gig: 3650
      )
      report.identities = [ Aggregators::ResponseObjects::Identity.from_pinwheel(data.call("request_identity_response.json")) ]
      report.incomes = [ Aggregators::ResponseObjects::Income.from_pinwheel(data.call("request_income_metadata_response.json")) ]
      report.employments = [ Aggregators::ResponseObjects::Employment.from_pinwheel(data.call(employment_file), data.call("request_platform_response.json")) ]
      report.paystubs = data.call(paystubs_file).map { |paystub| Aggregators::ResponseObjects::Paystub.from_pinwheel(paystub) }
      report.gigs = data.call("request_end_user_shifts_response.json").map { |shift| Aggregators::ResponseObjects::Gig.from_pinwheel(shift) }
      report.instance_variable_set(:@fetched_days, 3650)
      report
    end

    paystub_files = Dir[Rails.root.join("spec/support/fixtures/pinwheel/request_end_user_*paystubs*_response.json")].map { |file| File.basename(file) }.sort

    paystub_files.each do |paystubs_file|
      it "matches the contract for a W-2 job with #{paystubs_file}" do
        payload = payload_for(pinwheel_report_from(employment_file: "request_employment_info_response.json", paystubs_file: paystubs_file))

        expect(payload["employment_records"].first["employment_type"]).to eq("W2")
        expect_contract_payload(payload)
      end
    end

    it "matches the contract for a gig job" do
      payload = payload_for(pinwheel_report_from(
        employment_file: "request_employment_info_gig_worker_response.json", paystubs_file: "request_end_user_paystubs_response.json"
      ))

      expect(payload["employment_records"].first["employment_type"]).to eq("GIG")
      expect(payload["employment_records"].first["gig_payments"]).to be_present
      expect_contract_payload(payload)
    end

    it "matches the contract when the employment status is null" do
      payload = payload_for(pinwheel_report_from(
        employment_file: "request_employment_info_response_null_employment_status_bug.json", paystubs_file: "request_end_user_paystubs_response.json"
      ))

      expect_contract_payload(payload)
    end
  end

  # One W-2 job and one gig job, then one provider value at a time set to something
  # the contract doesn't allow as-is.
  describe "provider values that don't fit the contract" do
    let(:w2_report) { build(:argyle_report, :with_argyle_account) }
    let(:gig_report) { build(:pinwheel_report, :with_pinwheel_account) }
    let(:report) do
      Aggregators::AggregatorReports::CompositeReport.new([ w2_report, gig_report ], days_to_fetch_for_w2: 90, days_to_fetch_for_gig: 90)
    end
    let(:w2_employment) { w2_report.employments.first }
    let(:w2_identity) { w2_report.identities.first }
    let(:w2_income) { w2_report.incomes.first }
    let(:paystub) { w2_report.paystubs.first }
    let(:gig_employment) { gig_report.employments.first }
    let(:payload) { payload_for(report) }
    let(:w2_record) { payload["employment_records"].find { |record| record["employment_type"] == "W2" } }
    let(:gig_record) { payload["employment_records"].find { |record| record["employment_type"] == "GIG" } }

    before do
      gig_employment.employment_type = :gig
      gig_report.gigs = [
        Aggregators::ResponseObjects::Gig.new(account_id: "account1", start_date: "2021-09-01", end_date: "2021-09-02", hours: 1.5, mileage: 12.0, compensation_amount: 1250)
      ]
    end

    it "matches the contract before anything is changed" do
      expect(w2_record["w2_payments"]).to be_present
      expect(gig_record["gig_payments"]).to be_present
      expect_contract_payload(payload)
    end

    describe "employer information" do
      it "sends an address with unusable parts as strings or null" do
        w2_employment.employer_address_parts = { "line1" => 123, "line2" => [], "city" => " ", "state" => nil, "postal_code" => 85072, "country" => "" }

        expect(w2_record["employer_information"]["employer_address"]).to eq(
          "line1" => "123", "line2" => nil, "city" => nil, "state" => nil, "postal_code" => "85072", "country" => "USA"
        )
        expect_contract_payload(payload)
      end

      it "sends null when the address isn't an object" do
        w2_employment.employer_address_parts = "202 Westlake Ave N, Seattle, WA 98109"

        expect(w2_record["employer_information"]["employer_address"]).to be_nil
        expect_contract_payload(payload)
      end

      it "sends a phone number that isn't a string as one" do
        w2_employment.employer_phone_number = 6045551234

        expect(w2_record["employer_information"]["employer_phone"]).to eq("6045551234")
        expect_contract_payload(payload)
      end
    end

    describe "employment status and dates" do
      [ "retired", "furloughed", "on_leave", "", 7 ].each do |status|
        it "sends null for the status #{status.inspect}, which the contract doesn't list" do
          w2_employment.status = status

          expect(w2_record["employment_status"]).to be_nil
          expect_contract_payload(payload)
        end
      end

      %w[employed active inactive terminated].each do |status|
        it "sends the status #{status} in capitals" do
          w2_employment.status = status

          expect(w2_record["employment_status"]).to eq(status.upcase)
          expect_contract_payload(payload)
        end
      end

      it "sends a date given with a time as the date alone" do
        w2_employment.start_date = "2021-01-01T08:30:00Z"
        w2_employment.termination_date = "2022-02-03 00:00:00"

        expect(w2_record).to include("employment_start_date" => "2021-01-01", "employment_end_date" => "2022-02-03")
        expect_contract_payload(payload)
      end

      {
        "01/02/2021" => "2021-01-02",
        "1/2/2021" => "2021-01-02",
        "12/31/2021 08:30:00" => "2021-12-31",
        "01/02/21" => "2021-01-02",
        "01-02-2021" => "2021-01-02",
        "20210102" => "2021-01-02",
        "January 2, 2021" => "2021-01-02",
        "2 Jan 2021" => "2021-01-02",
        "2 Jan 21" => "2021-01-02",
        "Jan-02-2021" => "2021-01-02",
        "01.02.2021" => "2021-01-02",
        " 2021-01-02 " => "2021-01-02"
      }.each do |value, sent|
        it "sends the date #{value.inspect} as #{sent}, as the PDF shows it" do
          w2_employment.start_date = value
          w2_employment.termination_date = value

          expect(w2_record).to include("employment_start_date" => sent, "employment_end_date" => sent)
          expect_contract_payload(payload)
        end
      end

      [ "not a date", "", "2021-13-45", "13/02/2021", "02/30/2021", "February 30, 2021", "0021-01-02", "0000-01-01", "next Tuesday" ].each do |value|
        it "sends null for the date #{value.inspect}" do
          w2_employment.start_date = value
          w2_employment.termination_date = value

          expect(w2_record).to include("employment_start_date" => nil, "employment_end_date" => nil)
          expect_contract_payload(payload)
        end
      end
    end

    describe "employee information" do
      [ "XXX-XX-XX12", "XXX-XX-", "1234", "12-345-6789", "unknown" ].each do |ssn|
        it "sends null for the SSN #{ssn.inspect}" do
          w2_identity.ssn = ssn

          expect(w2_record["employee_information"]["ssn"]).to be_nil
          expect_contract_payload(payload)
        end
      end

      it "sends a masked SSN as it is" do
        w2_identity.ssn = "XXX-XX-1234"

        expect(w2_record["employee_information"]["ssn"]).to eq("XXX-XX-1234")
        expect_contract_payload(payload)
      end

      it "sends a full SSN given without dashes in the contract's format" do
        w2_identity.ssn = "123456789"

        expect(w2_record["employee_information"]["ssn"]).to eq("123-45-6789")
        expect_contract_payload(payload)
      end

      it "sends null names when the provider has none" do
        w2_identity.first_name = nil
        w2_identity.last_name = nil
        w2_identity.full_name = nil
        w2_identity.ssn = nil

        expect_contract_payload(payload)
      end
    end

    describe "pay frequency and base compensation" do
      it "sends null for a pay frequency and a compensation unit the contract doesn't list" do
        w2_income.pay_frequency = "fortnightly"
        w2_income.compensation_unit = "per_shift"
        w2_income.compensation_amount = nil

        expect(w2_record["pay_frequency"]).to be_nil
        expect(w2_record["base_compensation"]).to eq("rate" => nil, "interval" => nil)
        expect_contract_payload(payload)
      end

      it "sends null base compensation fields when the account has no income data" do
        w2_report.incomes = []

        expect(w2_record["base_compensation"]).to eq("rate" => nil, "interval" => nil)
        expect_contract_payload(payload)
      end
    end

    describe "W-2 payments" do
      it "sends 0 for missing pay amounts and null for missing dates and hours" do
        paystub.gross_pay_amount = nil
        paystub.net_pay_amount = nil
        paystub.gross_pay_ytd = nil
        paystub.pay_period_start = nil
        paystub.pay_period_end = nil
        paystub.hours = nil
        paystub.earnings = nil
        paystub.deductions = nil

        payment = w2_record["w2_payments"].first
        expect(payment).to include("gross_pay" => 0, "net_pay" => 0, "gross_pay_ytd" => 0, "hours_worked" => nil, "base_hours_paid" => nil)
        expect(payment).to include("pay_period" => { "start" => nil, "end" => nil }, "gross_pay_line_items" => [], "deductions" => [])
        expect_contract_payload(payload)
      end

      it "sends dates given with a time, or as dates, as the date alone" do
        paystub.pay_date = "2021-09-20T00:00:00Z"
        paystub.pay_period_start = Date.new(2021, 9, 1)
        paystub.pay_period_end = "2021-09-15T23:59:59-05:00"

        expect(w2_record["w2_payments"].first).to include("pay_date" => "2021-09-20", "pay_period" => { "start" => "2021-09-01", "end" => "2021-09-15" })
        expect_contract_payload(payload)
      end

      it "sends null for dates it can't read" do
        paystub.pay_period_start = "last Tuesday-ish"
        paystub.pay_period_end = ""

        expect(w2_record["w2_payments"].first["pay_period"]).to eq("start" => nil, "end" => nil)
        expect_contract_payload(payload)
      end

      [ [ 80.30000000000001, 80.3 ], [ "40.5", 40.5 ], [ BigDecimal("37.125"), 37.13 ], [ 40, 40.0 ] ].each do |hours, sent|
        it "sends the hours #{hours.inspect} as the number #{sent}" do
          paystub.hours = hours

          expect(w2_record["w2_payments"].first).to include("hours_worked" => sent, "base_hours_paid" => sent)
          expect_contract_payload(payload)
        end
      end

      it "sends null for hours that aren't a number" do
        paystub.hours = "forty"

        expect(w2_record["w2_payments"].first["hours_worked"]).to be_nil
        expect_contract_payload(payload)
      end

      it "sends monthly hours to two decimal places" do
        w2_report.paystubs.each { |each_paystub| each_paystub.hours = 13.433333333 }

        expect(w2_record["w2_monthly_summaries"].map { |summary| summary["total_hours"] }).to all(eq(13.43))
        expect_contract_payload(payload)
      end

      it "leaves out earnings and deductions with no amount and keeps the rest" do
        paystub.earnings = [
          Aggregators::ResponseObjects::Earning.new(name: "Regular", amount: 80000),
          Aggregators::ResponseObjects::Earning.new(name: nil, amount: 0),
          Aggregators::ResponseObjects::Earning.new(name: "Memo", amount: nil)
        ]
        paystub.deductions = [
          OpenStruct.new(category: "Medical", tax: "pre_tax", amount: 5000),
          OpenStruct.new(category: nil, tax: "something_new", amount: 0),
          OpenStruct.new(category: "Roth", tax: nil, amount: "1250"),
          OpenStruct.new(category: "Memo", tax: "unknown", amount: nil)
        ]

        payment = w2_record["w2_payments"].first
        expect(payment["gross_pay_line_items"]).to eq([ { "name" => "Regular", "amount" => 800.0 }, { "name" => nil, "amount" => 0.0 } ])
        expect(payment["deductions"]).to eq([
          { "name" => "Medical", "amount" => 50.0, "type" => "PRETAX" },
          { "name" => nil, "amount" => 0.0, "type" => "UNKNOWN" },
          { "name" => "Roth", "amount" => 12.5, "type" => "UNKNOWN" }
        ])
        expect_contract_payload(payload)
      end

      it "sends only 4-digit account numbers" do
        paystub.direct_deposit_accounts = [ "1111", "623", "", nil, 2222, "12345", "x999" ]
        paystub.payout_card_accounts = "4444"

        payment = w2_record["w2_payments"].first
        expect(payment["direct_deposit_accounts"]).to eq([ "1111", "2222" ])
        expect(payment["payout_card_accounts"]).to eq([ "4444" ])
        expect_contract_payload(payload)
      end

      it "sends empty arrays when the job has no paystubs" do
        w2_report.paystubs = []

        expect(w2_record).to include("w2_monthly_summaries" => [], "w2_payments" => [])
        expect_contract_payload(payload)
      end
    end

    describe "gig payments and summaries" do
      def gig(**attributes)
        Aggregators::ResponseObjects::Gig.new(account_id: "account1", start_date: "2021-09-01", end_date: "2021-09-02", compensation_amount: 1250, **attributes)
      end

      it "leaves out gigs with no end date, an unreadable one, or no pay" do
        gig_report.gigs = [ gig, gig(end_date: nil), gig(end_date: "soon"), gig(compensation_amount: nil), gig(end_date: "2021-09-03T04:05:06Z", compensation_amount: 0) ]

        expect(gig_record["gig_payments"]).to eq([
          { "pay_date" => "2021-09-02", "amount" => 12.5 },
          { "pay_date" => "2021-09-03", "amount" => 0.0 }
        ])
        expect_contract_payload(payload)
      end

      it "sends monthly hours and miles to two decimal places" do
        gig_report.gigs = [ gig(hours: 1.333333, mileage: 7.456215), gig(hours: 0.1, mileage: 0.2) ]
        gig_report.paystubs = []

        summary = gig_record["gig_monthly_summaries"].first
        expect(summary["total_hours"]).to eq(1.43)
        expect(summary["mileage_expenses"].first["miles"]).to eq(7.66)
        expect_contract_payload(payload)
      end

      it "sends null hours and miles when no gig has them" do
        gig_report.gigs = [ gig(hours: nil, mileage: nil) ]
        gig_report.paystubs = []

        summary = gig_record["gig_monthly_summaries"].first
        expect(summary["mileage_expenses"].first["miles"]).to be_nil
        expect_contract_payload(payload)
      end

      it "sends empty arrays when the job has no gigs or paystubs" do
        gig_report.gigs = []
        gig_report.paystubs = []

        expect(gig_record).to include("gig_monthly_summaries" => [], "gig_payments" => [])
        expect_contract_payload(payload)
      end
    end

    describe "the fields each object carries" do
      it "sends every contract field on an employment record, null or not" do
        payload["employment_records"].each do |record|
          expect(record.keys).to contain_exactly(
            "employment_type", "employer_information", "employment_status", "employment_start_date", "employment_end_date",
            "employee_information", "pay_frequency", "base_compensation",
            "w2_monthly_summaries", "w2_payments", "gig_monthly_summaries", "gig_payments"
          )
          expect(record["employer_information"].keys).to contain_exactly("employer_name", "employer_phone", "employer_address")
          expect(record["employee_information"].keys).to contain_exactly("first_name", "last_name", "full_name", "ssn")
          expect(record["base_compensation"].keys).to contain_exactly("rate", "interval")
        end
      end

      it "sends only the other employment type's arrays as null" do
        expect(w2_record).to include("gig_monthly_summaries" => nil, "gig_payments" => nil)
        expect(gig_record).to include("w2_monthly_summaries" => nil, "w2_payments" => nil)
      end

      it "sends every contract field on W-2 summaries and payments" do
        expect(w2_record["w2_monthly_summaries"]).to all(satisfy { |summary|
          summary.keys.sort == %w[gross_income month number_of_paychecks partial_month partial_month_end partial_month_start total_hours year]
        })
        expect(w2_record["w2_payments"]).to all(satisfy { |payment|
          payment.keys.sort == %w[base_hours_paid deductions direct_deposit_accounts gross_pay gross_pay_line_items gross_pay_ytd hours_worked net_pay pay_date pay_period payout_card_accounts]
        })
      end

      it "sends every contract field on gig summaries and payments" do
        expect(gig_record["gig_monthly_summaries"]).to all(satisfy { |summary|
          summary.keys.sort == %w[gross_earnings mileage_expenses month total_hours year] &&
            summary["mileage_expenses"].all? { |expense| expense.keys.sort == %w[miles rate] }
        })
        expect(gig_record["gig_payments"]).to all(satisfy { |payment| payment.keys.sort == %w[amount pay_date] })
      end

      it "sends the report metadata the contract requires" do
        metadata = payload["report_metadata"]

        expect(metadata["confirmation_code"]).to eq("CONTRACT1")
        expect(metadata["consent_timestamp_utc"]).to match(/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/)
        expect(metadata["filenames"].keys).to contain_exactly("sftp", "s3")
        expect(payload["client_information"]).to include("case_number", "additional_jobs_to_report")
        expect(payload["paystub_images_included"]).to be(true).or be(false)
      end
    end
  end

  describe "the validator itself" do
    let(:report) { build(:argyle_report, :with_argyle_account) }

    it "rejects the shapes a partner rejected in production" do
      payload = payload_for(report)
      record = payload["employment_records"].first
      record["employer_information"]["employer_address"] = "202 Westlake Ave N, Seattle, WA 98109"
      record["w2_payments"].first["deductions"] << { "name" => "Memo", "type" => "UNKNOWN", "amount" => nil }

      expect(contract_errors(payload).map { |error| error[:field] }).to contain_exactly(
        "employment_records[0].employer_information.employer_address",
        "employment_records[0].w2_payments[0].deductions[#{record['w2_payments'].first['deductions'].size - 1}].amount"
      )
    end
  end
end
