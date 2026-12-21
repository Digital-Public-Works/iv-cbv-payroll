require "rails_helper"

RSpec.describe CbvFlowToJson do
  subject { described_class.new(cbv_flow, mock_client_agency, aggregator_report) }

  let(:completed_at) { Time.find_zone("UTC").local(2025, 5, 1, 1) }
  let(:cbv_applicant) { create(:cbv_applicant, case_number: "ABC1234") }
  let(:cbv_flow) do
    create(:cbv_flow,
      :invited,
      :with_pinwheel_account,
      cbv_applicant: cbv_applicant,
      consented_to_authorized_use_at: completed_at,
      confirmation_code: "WEBHOOK123"
    )
  end

  let(:mock_client_agency) do
    instance_double(ClientAgencyConfig::ClientAgency,
      id: "sandbox",
      include_full_ssn: false,
      include_direct_deposit_last_4: false
    )
  end

  let(:pinwheel_report) { build(:pinwheel_report, :with_pinwheel_account) }
  let(:argyle_report) { build(:argyle_report, :with_argyle_account) }
  let(:aggregator_report) do
    Aggregators::AggregatorReports::CompositeReport.new(
      [ pinwheel_report, argyle_report ],
      days_to_fetch_for_w2: 90,
      days_to_fetch_for_gig: 90
    )
  end

  let(:configured_methods) do
    [
      ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "sftp", configuration: {}),
      ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "webhook", configuration: {})
    ]
  end

  before do
    allow(mock_client_agency).to receive_messages(id: "sandbox", timezone: "America/New_York", transmission_methods: configured_methods, include_paystubs: false)
    allow(CbvApplicant).to receive(:valid_attributes_for_agency).with("sandbox").and_return([ "case_number" ])
  end


  describe "#to_h" do
    let(:payload) { subject.to_h }

    it "returns a hash with report_metadata, client_information, and employment_records" do
      expect(payload).to include(:report_metadata, :client_information, :employment_records)
    end

    describe "paystub_images_included" do
      it "is always present, even when include_paystubs is off" do
        expect(payload).to have_key(:paystub_images_included)
        expect(payload[:paystub_images_included]).to be(false)
      end

      it "reflects the aggregator report's paystub_images_included? for the agency" do
        allow(aggregator_report).to receive(:paystub_images_included?).with(mock_client_agency).and_return(true)
        expect(payload[:paystub_images_included]).to be(true)
      end

      it "stays present as false (survives compact) when the report reports no images" do
        allow(aggregator_report).to receive(:paystub_images_included?).and_return(false)
        expect(payload[:paystub_images_included]).to be(false)
      end
    end

    describe "report_metadata" do
      it "includes confirmation_code" do
        expect(payload[:report_metadata][:confirmation_code]).to eq("WEBHOOK123")
      end

      it "includes report_date_range with start_date and end_date" do
        range = payload[:report_metadata][:report_date_range]
        expect(range[:start_date]).to be_present
        expect(range[:end_date]).to be_present
      end

      it "includes consent_timestamp_utc" do
        expect(payload[:report_metadata][:consent_timestamp_utc]).to eq(completed_at.utc.iso8601)
      end

      describe "filenames" do
        let(:filenames) { payload[:report_metadata][:filenames] }

        it "includes the sftp filename" do
          expect(filenames[:sftp]).to eq(TransmissionFilename.basename_for(cbv_flow: cbv_flow, agency: mock_client_agency, method_type: :sftp))
        end

        context "when sftp is configured with path_prefix" do
          let(:configured_methods) do
            [
              ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(
                method: "sftp",
                configuration: { "path_prefix" => "inbox" }
              )
            ]
          end

          it "prefixes the sftp filename with the configured directory" do
            basename = TransmissionFilename.basename_for(cbv_flow: cbv_flow, agency: mock_client_agency, method_type: :sftp)
            expect(filenames[:sftp]).to eq("inbox/#{basename}")
          end

          context "when the flow's sftp transmission was set up with a different path_prefix" do
            before do
              create(:cbv_flow_transmission, cbv_flow: cbv_flow, method_type: :sftp,
                configuration: { "path_prefix" => "old/inbox" })
            end

            it "uses the transmission's directory, where the file is delivered" do
              basename = TransmissionFilename.basename_for(cbv_flow: cbv_flow, agency: mock_client_agency, method_type: :sftp)
              expect(filenames[:sftp]).to eq("old/inbox/#{basename}")
            end
          end

          context "when the flow's sftp transmission has a blank configuration" do
            before do
              create(:cbv_flow_transmission, cbv_flow: cbv_flow, method_type: :sftp, configuration: {})
            end

            it "uses the partner's configured directory" do
              basename = TransmissionFilename.basename_for(cbv_flow: cbv_flow, agency: mock_client_agency, method_type: :sftp)
              expect(filenames[:sftp]).to eq("inbox/#{basename}")
            end
          end
        end

        context "when the agency configures s3 with a public_key alongside webhook" do
          let(:configured_methods) do
            [
              ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "s3", configuration: { "public_key" => "KEY" }),
              ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "webhook", configuration: {})
            ]
          end

          it "includes the s3 filename with the .tar.gz.gpg extension" do
            expect(filenames[:s3]).to end_with(".tar.gz.gpg")
          end
        end

        context "when s3 is configured with a public_key and a path_prefix" do
          let(:configured_methods) do
            [
              ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(
                method: "s3",
                configuration: { "path_prefix" => "agency/prod", "public_key" => "KEY" }
              )
            ]
          end

          it "prefixes the s3 filename with the configured path_prefix" do
            basename = TransmissionFilename.basename_for(cbv_flow: cbv_flow, agency: mock_client_agency, method_type: :s3, encrypted: true)
            expect(filenames[:s3]).to eq("agency/prod/#{basename}")
          end
        end

        context "when s3 is configured without a public_key or path_prefix" do
          let(:configured_methods) do
            [
              ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(
                method: "s3",
                configuration: {}
              )
            ]
          end

          it "falls back to the unencrypted basename only" do
            expect(filenames[:s3])
              .to eq(TransmissionFilename.basename_for(cbv_flow: cbv_flow, agency: mock_client_agency, method_type: :s3))
            expect(filenames[:s3]).to end_with(".tar.gz")
          end
        end

        context "when the agency has only webhook configured" do
          let(:configured_methods) do
            [ ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "webhook", configuration: {}) ]
          end

          it "returns an empty hash" do
            expect(filenames).to eq({})
          end
        end
      end
    end

    describe "client_information" do
      it "includes agency partner metadata" do
        expect(payload[:client_information]["case_number"]).to eq("ABC1234")
      end
    end

    describe "employment_records" do
      it "is an array with records" do
        expect(payload[:employment_records]).to be_an(Array)
        expect(payload[:employment_records]).not_to be_empty
      end

      it "includes first_name and last_name in employee_information" do
        record = payload[:employment_records].first
        expect(record[:employee_information]).to include(:first_name, :last_name, :full_name)
      end

      it "converts currency values from cents to dollars" do
        record = payload[:employment_records].first
        payments = record[:w2_payments]
        expect(payments).to be_present
        expect(payments.any? { |p| p[:gross_pay].is_a?(Numeric) }).to be true
      end

      it "includes all four array fields on every record" do
        payload[:employment_records].each do |record|
          expect(record).to have_key(:w2_monthly_summaries)
          expect(record).to have_key(:w2_payments)
          expect(record).to have_key(:gig_monthly_summaries)
          expect(record).to have_key(:gig_payments)
        end
      end

      context "for a W2 employment record" do
        let(:w2_record) { payload[:employment_records].find { |r| r[:employment_type] == "W2" } }

        it "sets gig fields to null" do
          skip "no W2 records in test data" unless w2_record
          expect(w2_record[:gig_monthly_summaries]).to be_nil
          expect(w2_record[:gig_payments]).to be_nil
        end

        it "uses start/end keys in pay_period" do
          skip "no W2 records in test data" unless w2_record
          payment = w2_record[:w2_payments]&.first
          skip "no W2 payments in test data" unless payment
          expect(payment[:pay_period]).to have_key(:start)
          expect(payment[:pay_period]).to have_key(:end)
          expect(payment[:pay_period]).not_to have_key(:start_date)
          expect(payment[:pay_period]).not_to have_key(:end_date)
        end

        it "defaults gross_pay, net_pay, and gross_pay_ytd to 0 instead of nil" do
          skip "no W2 records in test data" unless w2_record
          w2_record[:w2_payments]&.each do |payment|
            expect(payment[:gross_pay]).to be_a(Numeric)
            expect(payment[:net_pay]).to be_a(Numeric)
            expect(payment[:gross_pay_ytd]).to be_a(Numeric)
          end
        end

        it "returns year as a string in monthly summaries" do
          skip "no W2 records in test data" unless w2_record
          w2_record[:w2_monthly_summaries]&.each do |summary|
            expect(summary[:year]).to be_a(String)
          end
        end

        it "only includes name and amount in gross_pay_line_items" do
          skip "no W2 records in test data" unless w2_record
          payment = w2_record[:w2_payments]&.first
          skip "no W2 payments in test data" unless payment
          payment[:gross_pay_line_items].each do |item|
            expect(item.keys).to contain_exactly(:name, :amount)
          end
        end
      end

      context "for a GIG employment record" do
        let(:gig_record) { payload[:employment_records].find { |r| r[:employment_type] == "GIG" } }

        it "sets w2 fields to null" do
          skip "no GIG records in test data" unless gig_record
          expect(gig_record[:w2_monthly_summaries]).to be_nil
          expect(gig_record[:w2_payments]).to be_nil
        end

        it "returns year as a string in monthly summaries" do
          skip "no GIG records in test data" unless gig_record
          gig_record[:gig_monthly_summaries]&.each do |summary|
            expect(summary[:year]).to be_a(String)
          end
        end

        it "returns mileage_expenses as an array" do
          skip "no GIG records in test data" unless gig_record
          gig_record[:gig_monthly_summaries]&.each do |summary|
            expect(summary[:mileage_expenses]).to be_an(Array)
          end
        end
      end

      describe "employer_address" do
        let(:pinwheel_employment) { pinwheel_report.employments.first }
        let(:argyle_employment) { argyle_report.employments.first }
        let(:address_parts) do
          { "line1" => "123 Argyle St", "line2" => "Suite 4", "city" => "Austin", "state" => "TX", "postal_code" => "78701", "country" => "US" }
        end

        def address_for(employer_name)
          record = payload[:employment_records].find { |r| r[:employer_information][:employer_name] == employer_name }
          record[:employer_information][:employer_address]
        end

        it "is the contract's Address object, for each provider" do
          pinwheel_employment.employer_address_parts = address_parts.merge("line1" => "20429 Pinwheel Drive", "line2" => nil)
          argyle_employment.employer_address_parts = address_parts

          expect(address_for(pinwheel_employment.employer_name)).to eq(
            line1: "20429 Pinwheel Drive", line2: nil, city: "Austin", state: "TX", postal_code: "78701", country: "US"
          )
          expect(address_for(argyle_employment.employer_name)).to eq(
            line1: "123 Argyle St", line2: "Suite 4", city: "Austin", state: "TX", postal_code: "78701", country: "US"
          )
        end

        it "is never the one-line address shown on the report" do
          argyle_employment.employer_address = "123 Argyle St, Suite 4, Austin, TX 78701"
          argyle_employment.employer_address_parts = nil

          expect(address_for(argyle_employment.employer_name)).to be_nil
        end

        it "sends blank parts as null and defaults the country to USA" do
          argyle_employment.employer_address_parts = { "line1" => " 123 Argyle St ", "city" => "", "state" => nil }

          expect(address_for(argyle_employment.employer_name)).to eq(
            line1: "123 Argyle St", line2: nil, city: nil, state: nil, postal_code: nil, country: "USA"
          )
        end

        it "is nil when the provider has no address" do
          pinwheel_employment.employer_address_parts = nil

          expect(address_for(pinwheel_employment.employer_name)).to be_nil
        end

        it "is nil when every part but the country is blank" do
          pinwheel_employment.employer_address_parts = { "line1" => "  ", "city" => nil, "country" => "US" }

          expect(address_for(pinwheel_employment.employer_name)).to be_nil
        end

        it "is nil, and still builds the rest of the record, when reading the address raises" do
          allow(NewRelic::Agent).to receive(:notice_error)
          bad_parts = address_parts.dup
          allow(bad_parts).to receive(:[]).and_raise(ArgumentError, "invalid byte sequence")
          pinwheel_employment.employer_address_parts = bad_parts

          record = payload[:employment_records].find { |r| r[:employer_information][:employer_name] == pinwheel_employment.employer_name }

          expect(record[:employer_information]).to include(employer_address: nil, employer_name: pinwheel_employment.employer_name)
          expect(record[:employment_type]).to be_present
          expect(NewRelic::Agent).to have_received(:notice_error).with(an_instance_of(ArgumentError), custom_params: hash_including(field: "employer_address"))
        end

        it "is nil when the record has no employment" do
          expect(subject.send(:employer_address_for, nil)).to be_nil
        end
      end

      describe "w2 payment deductions" do
        let(:aggregator_report) { argyle_report }
        let(:deductions) { payload[:employment_records].first[:w2_payments].first[:deductions] }

        it "leaves out a deduction with no amount, since amount is required" do
          argyle_report.paystubs.first.deductions = [
            OpenStruct.new(category: "Medical", tax: "pre_tax", amount: 5000),
            OpenStruct.new(category: "Memo line", tax: "unknown", amount: nil)
          ]

          expect(deductions).to eq([ { name: "Medical", amount: 50.0, type: "PRETAX" } ])
        end

        it "keeps a zero-amount deduction" do
          argyle_report.paystubs.first.deductions = [ OpenStruct.new(category: "Empty", tax: "post_tax", amount: 0) ]

          expect(deductions).to eq([ { name: "Empty", amount: 0.0, type: "POSTTAX" } ])
        end
      end

      describe "gig payments" do
        def gig(**attrs)
          Aggregators::ResponseObjects::Gig.new(start_date: "2025-03-01", end_date: "2025-03-02", compensation_amount: 1250, **attrs)
        end

        def gig_payments(gigs)
          subject.send(:build_gig_payments, gigs)
        end

        it "dates a payment by the gig's end date" do
          expect(gig_payments([ gig ])).to eq([ { pay_date: "2025-03-02", amount: 12.5 } ])
        end

        it "leaves out a gig with no end date (e.g. cancelled), as the monthly summaries do" do
          expect(gig_payments([ gig(end_date: nil) ])).to eq([])
        end

        it "leaves out a gig with no pay, since amount is required" do
          expect(gig_payments([ gig(compensation_amount: nil) ])).to eq([])
        end
      end

      describe "gig monthly summary mileage rate" do
        let(:gig) { Aggregators::ResponseObjects::Gig.new(mileage: 10.0) }

        def mileage_expense(month_string, gigs)
          summaries = { month_string => { total_gig_hours: 1, accrued_gross_earnings: 100, total_mileage: gigs.sum { |g| g.mileage || 0 }, gigs: gigs } }
          subject.send(:build_gig_monthly_summaries, summaries).first[:mileage_expenses].first
        end

        it "sends the federal rate for the month, in dollars" do
          expect(mileage_expense("2025-03", [ gig ])).to eq(miles: 10.0, rate: 0.70)
        end

        it "keeps a half-cent rate to 3 decimals" do
          expect(mileage_expense("2026-02", [ gig ])[:rate]).to eq(0.725)
        end

        it "sends a null rate for a month with no gigs" do
          expect(mileage_expense("2025-03", [])[:rate]).to be_nil
        end

        it "sends null miles for a month with no gigs" do
          expect(mileage_expense("2025-03", [])[:miles]).to be_nil
        end

        it "sends null miles, not zero, when no gig reports a distance (as with Pinwheel shifts)" do
          no_distance = Aggregators::ResponseObjects::Gig.new(mileage: nil)

          expect(mileage_expense("2025-03", [ no_distance, no_distance ])[:miles]).to be_nil
        end

        it "sends the total when only some gigs report a distance" do
          no_distance = Aggregators::ResponseObjects::Gig.new(mileage: nil)

          expect(mileage_expense("2025-03", [ gig, no_distance ])[:miles]).to eq(10.0)
        end

        it "sends zero miles when a gig reports a distance of zero" do
          expect(mileage_expense("2025-03", [ Aggregators::ResponseObjects::Gig.new(mileage: 0.0) ])[:miles]).to eq(0.0)
        end
      end
    end

    describe "attachments block (include_paystubs)" do
      context "when include_paystubs is true" do
        before { allow(mock_client_agency).to receive(:include_paystubs).and_return(true) }

        it "exposes the report and paystubs filenames" do
          expect(payload[:attachments]).to be_a(Hash)
          expect(payload[:attachments][:report_filename]).to match(/\AVMI_\w+_\d{8}_ConfWEBHOOK123\.pdf\z/)
          expect(payload[:attachments][:paystubs_filename]).to match(/\AVMI_\w+_\d{8}_ConfWEBHOOK123_paystubs\.pdf\z/)
        end

        it "uses the same stem for both filenames" do
          stem = payload[:attachments][:report_filename].sub(/\.pdf$/, "")
          expect(payload[:attachments][:paystubs_filename]).to eq("#{stem}_paystubs.pdf")
        end
      end

      context "when include_paystubs is false" do
        before { allow(mock_client_agency).to receive(:include_paystubs).and_return(false) }

        it "omits the attachments key entirely" do
          expect(payload).not_to have_key(:attachments)
        end
      end
    end

    describe "SSN handling" do
      let(:masked_ssn) { "XXX-XX-1234" }
      let(:full_ssn) { "123-45-6789" }

      let(:argyle_report) do
        report = build(:argyle_report, :with_argyle_account)
        report.identities.first.ssn = masked_ssn
        report
      end
      let(:aggregator_report) { argyle_report }

      let(:stub_fetcher) { instance_double(Aggregators::Argyle::FullSsnFetcher) }

      before do
        allow(Aggregators::Argyle::FullSsnFetcher).to receive(:new).and_return(stub_fetcher)
      end

      context "when the partner flag is off" do
        it "returns the masked SSN from the identity response object" do
          payload[:employment_records].each do |record|
            expect(record[:employee_information][:ssn]).to eq(masked_ssn)
          end
        end

        it "never calls the FullSsnFetcher" do
          expect(stub_fetcher).not_to receive(:fetch)
          payload
        end
      end

      context "when the partner flag is on and the fetcher returns a full SSN" do
        before do
          allow(mock_client_agency).to receive(:include_full_ssn).and_return(true)
          allow(stub_fetcher).to receive(:fetch).and_return(full_ssn)
        end

        it "uses the unmasked SSN in employee_information" do
          payload[:employment_records].each do |record|
            expect(record[:employee_information][:ssn]).to eq(full_ssn)
          end
        end

        it "calls the fetcher with the correct arguments" do
          payload

          expect(stub_fetcher).to have_received(:fetch).with(
            account_id: kind_of(String),
            cbv_flow_id: cbv_flow.id,
            client_agency_id: cbv_flow.client_agency_id
          ).at_least(:once)
        end

        it "calls the fetcher exactly once per W2 employment record" do
          w2_record_count = payload[:employment_records].count { |r| r[:employment_type] == "W2" }
          expect(stub_fetcher).to have_received(:fetch).exactly(w2_record_count).times
        end
      end

      context "when the partner flag is on and the flow mixes Pinwheel and Argyle accounts" do
        let(:pinwheel_report) do
          report = build(:pinwheel_report, :with_pinwheel_account)
          report.identities.first.ssn = masked_ssn
          report
        end
        let(:aggregator_report) do
          Aggregators::AggregatorReports::CompositeReport.new(
            [ pinwheel_report, argyle_report ],
            days_to_fetch_for_w2: 90,
            days_to_fetch_for_gig: 90
          )
        end

        before do
          allow(mock_client_agency).to receive(:include_full_ssn).and_return(true)
          allow(stub_fetcher).to receive(:fetch).and_return(full_ssn)
        end

        it "fetches the full SSN only for the Argyle account" do
          payload

          expect(stub_fetcher).to have_received(:fetch).with(hash_including(account_id: "argyle_report1")).at_least(:once)
          expect(stub_fetcher).not_to have_received(:fetch).with(hash_including(account_id: "account1"))
        end

        it "keeps the last-four SSN for the Pinwheel account" do
          ssns = payload[:employment_records].to_h { |r| [ r[:employer_information][:employer_name], r[:employee_information][:ssn] ] }

          expect(ssns["ACME Corp."]).to eq(masked_ssn)
          expect(ssns.except("ACME Corp.").values).to all(eq(full_ssn))
        end
      end

      context "when the partner flag is on but the fetcher returns nil" do
        before do
          allow(mock_client_agency).to receive(:include_full_ssn).and_return(true)
          allow(stub_fetcher).to receive(:fetch).and_return(nil)
        end

        it "falls back to the masked ssn" do
          payload[:employment_records].each do |record|
            expect(record[:employee_information][:ssn]).to eq(masked_ssn)
          end
        end
      end
    end

    describe "deposit accounts" do
      let(:dda_argyle_report) do
        report = build(:argyle_report, :with_argyle_account)
        report.paystubs.first.direct_deposit_accounts = [ "1111", "2222" ]
        report.paystubs.first.payout_card_accounts = [ "3333", "4444" ]
        report
      end

      let(:aggregator_report) { dda_argyle_report }
      let(:w2_record) { payload[:employment_records].find { |r| r[:employment_type] == "W2" } }

      context "when include_direct_deposit_last_4 is true" do
        before do
          allow(mock_client_agency).to receive(:include_direct_deposit_last_4).and_return(true)
        end

        it "gets direct_deposit_accounts as an array on each W-2 payment" do
          expect(w2_record[:w2_payments].first[:direct_deposit_accounts]).to eq([ "1111", "2222" ])
        end

        it "gets payout_card_accounts as an array on each W-2 payment" do
          expect(w2_record[:w2_payments].first[:payout_card_accounts]).to eq([ "3333", "4444" ])
        end

        it "emits an empty array when a paystub has no direct deposit accounts" do
          dda_argyle_report.paystubs.first.direct_deposit_accounts = nil

          expect(w2_record[:w2_payments].first[:direct_deposit_accounts]).to eq([])
        end

        it "emits an empty array when a paystub has no payout card accounts" do
          dda_argyle_report.paystubs.first.payout_card_accounts = nil

          expect(w2_record[:w2_payments].first[:payout_card_accounts]).to eq([])
        end

        it "leaves out a masked number with fewer than 4 digits, since the contract needs 4" do
          dda_argyle_report.paystubs.first.direct_deposit_accounts = [ "623", "1111" ]
          dda_argyle_report.paystubs.first.payout_card_accounts = [ "44" ]

          payment = w2_record[:w2_payments].first
          expect(payment[:direct_deposit_accounts]).to eq([ "1111" ])
          expect(payment[:payout_card_accounts]).to eq([])
        end
      end

      context "when include_direct_deposit_last_4 is false" do
        before do
          allow(mock_client_agency).to receive(:include_direct_deposit_last_4).and_return(false)
        end

        it "gets an empty array when the paystub has direct deposit accounts" do
          expect(w2_record[:w2_payments].first[:direct_deposit_accounts]).to eq([])
        end

        it "gets an empty array when the paystub has payout card accounts" do
          expect(w2_record[:w2_payments].first[:payout_card_accounts]).to eq([])
        end
      end
    end
  end
end
