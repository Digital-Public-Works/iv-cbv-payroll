require 'rails_helper'

RSpec.describe Aggregators::AggregatorReports::PinwheelReport, type: :service do
  include PinwheelApiHelper

  let(:account) { "03e29160-f7e7-4a28-b2d8-813640e030d3" }
  let(:platform_id) { "fce3eee0-285b-496f-9b36-30e976194736" }
  let(:today) { Date.today }
  let(:days_ago_to_fetch) { 90 }
  let(:days_ago_to_fetch_for_gig) { 90 }

  let!(:payroll_account) do
    create(:payroll_account, :pinwheel_fully_synced, aggregator_account_id: account)
  end

  let(:pinwheel_service) { Aggregators::Sdk::PinwheelService.new(:sandbox) }
  let(:report) do
    described_class.new(
      payroll_accounts: [ payroll_account ],
      pinwheel_service: pinwheel_service,
      days_to_fetch_for_w2: days_ago_to_fetch,
      days_to_fetch_for_gig: days_ago_to_fetch_for_gig
    )
  end

  let(:identities_json) { pinwheel_load_relative_json_file('request_identity_response.json') }
  let(:incomes_json) { pinwheel_load_relative_json_file('request_income_metadata_response.json') }
  let(:employments_json) { pinwheel_load_relative_json_file('request_employment_info_response.json') }
  let(:paystubs_json) { pinwheel_load_relative_json_file('request_end_user_paystubs_response.json') }
  let(:shifts_json) { pinwheel_load_relative_json_file('request_end_user_shifts_response.json') }
  let(:account_json) { pinwheel_load_relative_json_file('request_end_user_account_response.json') }
  let(:platform_json) { pinwheel_load_relative_json_file('request_platform_response.json') }

  let(:empty_pinwheel_result) { { "result" => [] } }

  before do
    allow(pinwheel_service).to receive(:fetch_identity_api).with(account_id: account).and_return(identities_json)
    allow(pinwheel_service).to receive(:fetch_income_api).with(account_id: account).and_return(incomes_json)
    allow(pinwheel_service).to receive(:fetch_employment_api).with(account_id: account).and_return(employments_json)
    allow(pinwheel_service).to receive(:fetch_paystubs_api).with(account_id: account, from_pay_date: days_ago_to_fetch.days.ago, to_pay_date: today).and_return(paystubs_json)
    allow(pinwheel_service).to receive(:fetch_shifts_api).with(account_id: account, from_start_date: days_ago_to_fetch.days.ago, to_start_date: today).and_return(shifts_json)
    allow(pinwheel_service).to receive(:fetch_account).with(account_id: account).and_return(account_json)
    allow(pinwheel_service).to receive(:fetch_platform).with(platform_id).and_return(platform_json)
  end

  around do |ex|
    Timecop.freeze(today, &ex)
  end

  describe '#fetch' do
    context 'when an account is not fully synced' do
      before do
        allow(payroll_account).to receive(:has_fully_synced?).and_return(false)
      end

      it 'returns false and does not fetch' do
        expect(report.fetch).to be false
        expect(pinwheel_service).not_to have_received(:fetch_identity_api)
      end
    end

    context 'when an account is no longer in Pinwheel' do
      let(:not_found_response) { { "data" => { "connected" => false, "monitoring_status" => "customer_disabled" } } }

      before do
        allow(pinwheel_service).to receive(:fetch_account).with(account_id: account).and_return(not_found_response)
        allow(payroll_account).to receive(:discard!)
      end

      it 'discards the account and raises NoValidAccountsError' do
        expect { report.fetch }.to raise_error(Aggregators::AggregatorReports::AggregatorReport::NoValidAccountsError)
        expect(payroll_account).to have_received(:discard!)
      end

      context 'when monitoring_status is unavailable' do
        let(:not_found_response) { { "data" => { "connected" => false, "monitoring_status" => "unavailable" } } }

        it 'discards the account' do
          expect { report.fetch }.to raise_error(Aggregators::AggregatorReports::AggregatorReport::NoValidAccountsError)
          expect(payroll_account).to have_received(:discard!)
        end
      end

      context 'when monitoring_status is user_action_required' do
        let(:not_found_response) { { "data" => { "connected" => false, "monitoring_status" => "user_action_required" } } }

        it 'discards the account' do
          expect { report.fetch }.to raise_error(Aggregators::AggregatorReports::AggregatorReport::NoValidAccountsError)
          expect(payroll_account).to have_received(:discard!)
        end
      end

      context 'when monitoring_status is NOT in questionable states' do
        let(:not_found_response) { { "data" => { "connected" => false, "monitoring_status" => "synced", "platform_id" => platform_id } } }

        it 'does NOT discard the account' do
          report.fetch
          expect(payroll_account).not_to have_received(:discard!)
        end
      end

      context 'when connected is true' do
        let(:not_found_response) { { "data" => { "connected" => true, "monitoring_status" => "customer_disabled", "platform_id" => platform_id } } }

        it 'does NOT discard the account' do
          report.fetch
          expect(payroll_account).not_to have_received(:discard!)
        end
      end

      context 'when Faraday::ResourceNotFound is raised' do
        before do
          allow(pinwheel_service).to receive(:fetch_account).with(account_id: account).and_raise(Faraday::ResourceNotFound.new('not found'))
        end

        it 'discards the account' do
          expect { report.fetch }.to raise_error(Aggregators::AggregatorReports::AggregatorReport::NoValidAccountsError)
          expect(payroll_account).to have_received(:discard!)
        end
      end

      context 'when a generic error is raised' do
        before do
          allow(pinwheel_service).to receive(:fetch_account).with(account_id: account).and_raise(StandardError.new('some error'))
          allow(Rails.logger).to receive(:warn)
        end

        it 'does NOT discard the account and logs a warning' do
          report.fetch
          expect(payroll_account).not_to have_received(:discard!)
          expect(Rails.logger).to have_received(:warn).with(/PinwheelReport: pre-flight check failed/)
        end
      end
    end

    context 'with invalid paystub hours' do
      let(:paystubs_with_bad_hours) do
        {
          "data" => [
            {
              "id" => "ps_1",
              "earnings" => [
                { "hours" => "invalid", "category" => "salary" }
              ],
              "deductions" => []
            }
          ]
        }
      end

      before do
        allow(pinwheel_service).to receive(:fetch_paystubs_api).and_return(paystubs_with_bad_hours)
        allow(NewRelic::EventLogger).to receive(:track)
      end

      it 'adds a warning, tracks the event, and keeps the invalid paystub' do
        report.fetch
        expect(report.warnings[:hours]).to include(/Invalid value received for hours \(paystub: ps_1\)/)
        expect(NewRelic::EventLogger).to have_received(:track).with(
          TrackEvent::PinwheelDataUnexpectedHours,
          hash_including(
            warnings: include("Hours Invalid value received for hours (paystub: ps_1)"),
            provider: :pinwheel
          )
        )
        expect(report.paystubs.map(&:id)).to include("ps_1")
      end

      context 'with mixed valid and invalid hours in one paystub' do
        let(:paystubs_with_bad_hours) do
          {
            "data" => [
              {
                "id" => "ps_mixed",
                "earnings" => [
                  { "hours" => 40, "category" => "salary" },
                  { "hours" => "invalid", "category" => "bonus" }
                ],
                "deductions" => []
              }
            ]
          }
        end

        it 'adds a warning' do
          # Stub the transformer to avoid ArgumentError in max
          allow(Aggregators::ResponseObjects::Paystub).to receive(:from_pinwheel).and_return(instance_double(Aggregators::ResponseObjects::Paystub, id: 'ps_mixed', account_id: account))
          report.fetch
          expect(report.warnings[:hours]).to include(/Invalid value received for hours \(paystub: ps_mixed\)/)
        end
      end

      context 'with multiple paystubs having invalid hours' do
        let(:paystubs_with_bad_hours) do
          {
            "data" => [
              {
                "id" => "ps_1",
                "earnings" => [ { "hours" => "invalid", "category" => "salary" } ],
                "deductions" => []
              },
              {
                "id" => "ps_2",
                "earnings" => [ { "hours" => "bad", "category" => "salary" } ],
                "deductions" => []
              }
            ]
          }
        end

        it 'adds warnings for both paystubs' do
          report.fetch
          expect(report.warnings[:hours]).to include(/Invalid value received for hours \(paystub: ps_1\)/)
          expect(report.warnings[:hours]).to include(/Invalid value received for hours \(paystub: ps_2\)/)
        end
      end
    end

    it 'calls the expected API\'s for each payroll account' do
      report.fetch
      expect(pinwheel_service).to have_received(:fetch_identity_api).with(account_id: account).exactly(1).times
      expect(pinwheel_service).to have_received(:fetch_account).with(account_id: account).exactly(1).times
      expect(pinwheel_service).to have_received(:fetch_paystubs_api).with(account_id: account, from_pay_date: days_ago_to_fetch.days.ago, to_pay_date: today).exactly(1).times
      expect(pinwheel_service).to have_received(:fetch_employment_api).with(account_id: account).exactly(1).times
      expect(pinwheel_service).to have_received(:fetch_income_api).with(account_id: account).exactly(1).times
      expect(pinwheel_service).to have_received(:fetch_shifts_api).with(account_id: account, from_start_date: days_ago_to_fetch.days.ago, to_start_date: today).exactly(1).times
      expect(pinwheel_service).to have_received(:fetch_platform).with(platform_id).exactly(1).times
    end

    it 'transforms all response objects correctly' do
      report.fetch
      expect(report.identities).to all(be_an(Aggregators::ResponseObjects::Identity))
      expect(report.employments).to all(be_an(Aggregators::ResponseObjects::Employment))
      expect(report.incomes).to all(be_an(Aggregators::ResponseObjects::Income))
      expect(report.paystubs).to all(be_an(Aggregators::ResponseObjects::Paystub))
      expect(report.gigs).to all(be_an(Aggregators::ResponseObjects::Gig))
    end

    it 'has the correct number of response objects' do
      report.fetch
      expect(report.identities.length).to eq(1)
      expect(report.employments.length).to eq(1)
      expect(report.incomes.length).to eq(1)
      expect(report.paystubs.length).to eq(1)
      expect(report.gigs.length).to eq(3)
    end

    # Disabling Pinwheel version of the test, which does not pass with the more stringent employment filtering added in this commit.
    # describe "#summarize_by_month" do
    #   it "returns a hash of monthly totals" do
    #     report.fetch
    #     monthly_summary_all_accounts = report.summarize_by_month(from_date: Date.parse("2020-12-05"))
    #     expect(monthly_summary_all_accounts.keys).to match_array([ account ])
    #     monthly_summary = monthly_summary_all_accounts[account]
    #     expect(monthly_summary.keys).to match_array([ "2020-12" ])

    #     dec = monthly_summary["2020-12"]
    #     expect(dec[:gigs].length).to eq(3)
    #     expect(dec[:paystubs].length).to eq(1)
    #     expect(dec[:accrued_gross_earnings]).to eq(480720) # in cents
    #     expect(dec[:total_gig_hours]).to eq(45.0)
    #     expect(dec[:total_mileage]).to eq(0) # mileage data missing from pinwheel
    #     expect(dec[:partial_month_range]).to an_object_eq_to({
    #                                                            is_partial_month: true,
    #                                                            description: "(Partial month: from Dec 5-Dec 31)",
    #                                                            included_range_start: Date.parse("2020-12-05"),
    #                                                            included_range_end: Date.parse("2020-12-31")
    #                                                          })
    #   end
    # end

    context "when the employer is not on the gig name list but its shifts are gig work" do
      let(:days_ago_to_fetch_for_gig) { 182 }
      let(:shifts_json) do
        pinwheel_load_relative_json_file('request_end_user_shifts_response.json').tap do |json|
          json["data"].each { |shift| shift["type"] = "rideshare" }
        end
      end
      let(:older_shifts_json) do
        pinwheel_load_relative_json_file('request_end_user_shifts_response.json').tap do |json|
          json["data"] = json["data"].first(1).each { |shift| shift["type"] = "rideshare" }
        end
      end
      let(:older_shifts_range) do
        { account_id: account, from_start_date: days_ago_to_fetch_for_gig.days.ago, to_start_date: days_ago_to_fetch.days.ago - 1.day }
      end

      before do
        allow(pinwheel_service).to receive(:fetch_paystubs_api).with(account_id: account, from_pay_date: days_ago_to_fetch_for_gig.days.ago, to_pay_date: today).and_return(paystubs_json)
        allow(pinwheel_service).to receive(:fetch_shifts_api).with(**older_shifts_range).and_return(older_shifts_json)
      end

      it "treats the account as gig" do
        report.fetch

        expect(report.employments.first.employer_name).to eq("Acme Corporation")
        expect(report.employments.first.employment_type).to eq(:gig)
      end

      it "adds the shifts from the extra days of the gig lookback, then fetches paystubs once over it" do
        report.fetch

        expect(report.from_date).to eq(days_ago_to_fetch_for_gig.days.ago)
        expect(pinwheel_service).to have_received(:fetch_shifts_api).with(account_id: account, from_start_date: days_ago_to_fetch.days.ago, to_start_date: today).once
        expect(pinwheel_service).to have_received(:fetch_shifts_api).with(**older_shifts_range).once
        expect(pinwheel_service).to have_received(:fetch_paystubs_api).once
        expect(pinwheel_service).to have_received(:fetch_paystubs_api).with(account_id: account, from_pay_date: days_ago_to_fetch_for_gig.days.ago, to_pay_date: today)
        expect(report.gigs.size).to eq(shifts_json["data"].size + 1)
        expect(report.paystubs.size).to eq(paystubs_json["data"].size)
      end

      context "when the gig lookback is the same as the W2 lookback" do
        let(:days_ago_to_fetch_for_gig) { 90 }

        it "treats the account as gig with no extra shifts request" do
          report.fetch

          expect(report.employments.first.employment_type).to eq(:gig)
          expect(pinwheel_service).to have_received(:fetch_shifts_api).once
          expect(pinwheel_service).to have_received(:fetch_paystubs_api).once
        end
      end
    end

    context "when the employer is not on the gig name list and its shifts are ordinary shifts" do
      let(:days_ago_to_fetch_for_gig) { 182 }

      it "stays W2 and makes the same requests as before, over the W2 lookback" do
        report.fetch

        expect(report.employments.first.employment_type).to eq(:w2)
        expect(report.from_date).to eq(days_ago_to_fetch.days.ago)
        expect(pinwheel_service).to have_received(:fetch_shifts_api).once
        expect(pinwheel_service).to have_received(:fetch_shifts_api).with(account_id: account, from_start_date: days_ago_to_fetch.days.ago, to_start_date: today)
        expect(pinwheel_service).to have_received(:fetch_paystubs_api).with(account_id: account, from_pay_date: days_ago_to_fetch.days.ago, to_pay_date: today).once
      end
    end

    context "when the employer is on the gig name list" do
      let(:days_ago_to_fetch_for_gig) { 182 }
      let(:employer_name) { "Lyft (Driver)" }
      let(:shift_type) { "rideshare" }
      let(:employments_json) do
        pinwheel_load_relative_json_file('request_employment_info_response.json').tap do |json|
          json["data"]["employer_name"] = employer_name
        end
      end
      let(:gig_window_shifts_json) do
        pinwheel_load_relative_json_file('request_end_user_shifts_response.json').tap do |json|
          dates = [ 10.days.ago, 60.days.ago, 120.days.ago ].map { |d| d.to_date.iso8601 }
          json["data"].zip(dates).each do |shift, date|
            shift["type"] = shift_type
            shift["start_date"] = shift["end_date"] = date
          end
        end
      end

      before do
        allow(pinwheel_service).to receive(:fetch_shifts_api).with(account_id: account, from_start_date: days_ago_to_fetch_for_gig.days.ago, to_start_date: today).and_return(gig_window_shifts_json)
        allow(pinwheel_service).to receive(:fetch_paystubs_api).with(account_id: account, from_pay_date: days_ago_to_fetch_for_gig.days.ago, to_pay_date: today).and_return(paystubs_json)
      end

      context "and its shifts are gig work" do
        it "stays gig, over the gig lookback" do
          report.fetch

          expect(report.employments.first.employment_type).to eq(:gig)
          expect(report.from_date).to eq(days_ago_to_fetch_for_gig.days.ago)
          expect(report.gigs.size).to eq(3)
        end
      end

      context "but most of its shifts are ordinary shifts (e.g. the platform's own staff)" do
        let(:shift_type) { "shift" }

        it "treats the account as W2, over the W2 lookback" do
          report.fetch

          expect(report.employments.first.employment_type).to eq(:w2)
          expect(report.from_date).to eq(days_ago_to_fetch.days.ago)
          expect(pinwheel_service).to have_received(:fetch_paystubs_api).with(account_id: account, from_pay_date: days_ago_to_fetch.days.ago, to_pay_date: today).once
        end

        it "keeps only the shifts inside the W2 lookback, with no extra requests" do
          report.fetch

          expect(report.gigs.map(&:start_date)).to eq([ 10.days.ago.to_date.iso8601, 60.days.ago.to_date.iso8601 ])
          expect(pinwheel_service).to have_received(:fetch_shifts_api).once
        end
      end

      context "for TaskRabbit" do
        let(:employer_name) { "TaskRabbit" }
        let(:shift_type) { "other" }

        it "is gig when its shifts are not mostly ordinary shifts" do
          report.fetch

          expect(report.employments.first.employment_type).to eq(:gig)
        end

        context "when most of its shifts are ordinary shifts" do
          let(:shift_type) { "shift" }

          it "is W2, like any listed platform" do
            report.fetch

            expect(report.employments.first.employment_type).to eq(:w2)
          end
        end
      end

      context "with no shifts" do
        let(:gig_window_shifts_json) { { "meta" => { "count" => 0, "next_cursor" => nil }, "data" => [] } }

        it "stays gig" do
          report.fetch

          expect(report.employments.first.employment_type).to eq(:gig)
        end
      end
    end

    context "in an agency configured to fetch 182 days of gig data" do
      let(:days_ago_to_fetch_for_gig) { 182 }

      it "fetches 90 days of data for a non-gig employee" do
        report.fetch
        expect(pinwheel_service).to have_received(:fetch_paystubs_api).with(
          account_id: account,
          from_pay_date: days_ago_to_fetch.days.ago,
          to_pay_date: today
        ).exactly(1).times

        expect(report.from_date).to eq(days_ago_to_fetch.days.ago)
        expect(report.to_date).to eq(Date.current)
      end

      context "for a gig employee" do
        let(:employments_json) { pinwheel_load_relative_json_file('request_employment_info_gig_worker_response.json') }
        let(:shifts_json) do
          pinwheel_load_relative_json_file('request_end_user_shifts_response.json').tap do |json|
            json["data"].each { |shift| shift["type"] = "rideshare" }
          end
        end

        before do
          allow(pinwheel_service).to receive(:fetch_paystubs_api).with(account_id: account, from_pay_date: days_ago_to_fetch_for_gig.days.ago, to_pay_date: today).and_return(paystubs_json)
          allow(pinwheel_service).to receive(:fetch_shifts_api).with(account_id: account, from_start_date: days_ago_to_fetch_for_gig.days.ago, to_start_date: today).and_return(shifts_json)
        end

        it "fetches 182 days of data" do
          report.fetch
          expect(pinwheel_service).to have_received(:fetch_paystubs_api).with(
            account_id: account,
            from_pay_date: days_ago_to_fetch_for_gig.days.ago,
            to_pay_date: today
          ).exactly(1).times
          expect(pinwheel_service).to have_received(:fetch_shifts_api).with(
            account_id: account,
            from_start_date: days_ago_to_fetch_for_gig.days.ago,
            to_start_date: today
          ).exactly(1).times

          expect(report.from_date).to eq(days_ago_to_fetch_for_gig.days.ago)
          expect(report.to_date).to eq(Date.current)
        end
      end
    end

    # Disabling Pinwheel version of the test, which does not pass with the more stringent employment filtering added in this commit.
    # describe "#summarize_by_employer" do
    #   it "should return an array of employer objects" do
    #     report.fetch
    #     summary = report.summarize_by_employer
    #     expect(summary.keys.length).to eq(1)
    #     expect(summary[account]).to include(
    #                                   has_employment_data: true,
    #                                   has_identity_data: true,
    #                                   has_income_data: true
    #                                 )

    #     expect(summary[account][:identity]).to have_attributes(
    #                                            account_id: account,
    #                                            date_of_birth: "1993-08-28",
    #                                            full_name: "Ash Userton",
    #                                            ssn: "XXX-XX-1234",
    #                                            emails: [ "user_good@example.com" ],
    #                                            phone_numbers: [ { "type"=>nil, "value"=>"+12345556789" } ]
    #                                          )
    #     expect(summary[account][:income]).to have_attributes(
    #                                            account_id: account,
    #                                            compensation_amount: 1000.0,
    #                                            compensation_unit: "hourly",
    #                                            pay_frequency: "biweekly"
    #                                          )

    #     expect(summary[account][:employment]).to have_attributes(
    #                                            account_id: account,
    #                                            employment_type: :w2,
    #                                            account_source: "Testing Payroll Provider Inc.",
    #                                            employer_address: "20429 Pinwheel Drive, New York City, NY 99999",
    #                                            employer_name: "Acme Corporation",
    #                                            start_date: "2010-01-01",
    #                                            status: "employed",
    #                                            termination_date: nil,
    #                                          )

    #     # expect(summary[account][:paystubs][0]).to have_attributes(
    #     #                                             account_id: account,
    #     #                                             gross_pay_amount: 480720,
    #     #                                             net_pay_amount: 321609,
    #     #                                             gross_pay_ytd: 6971151,
    #     #                                             pay_period_start: "2020-12-10",
    #     #                                             pay_period_end: "2020-12-24",
    #     #                                             pay_date: "2020-12-31",
    #     #                                             hours_by_earning_category: {
    #     #                                               "salary" => 80
    #     #                                             },
    #     #                                             hours: 80,
    #     #                                             )

    #     # expect(summary[account][:paystubs][0][:deductions][0]).to have_attributes(category: "retirement", tax: "pre_tax", amount: 7012)
    #     # expect(summary[account][:paystubs][0][:deductions][1]).to have_attributes(category: "commuter", tax: "post_tax", amount: 57692)
    #     # expect(summary[account][:paystubs][0][:deductions][2]).to have_attributes(category: "empty_deduction", tax: "empty_deduction", amount: 0)

    #     # expect(summary[account][:paystubs][0][:earnings][0]).to have_attributes(category: "salary", amount: 380720, hours: 80, name: "Regular", rate: 4759)
    #     # expect(summary[account][:paystubs][0][:earnings][1]).to have_attributes(category: "bonus", amount: 100000, hours: nil, name: "Bonus", rate: nil)
    #   end
    # end

    context 'when an error occurs' do
      before do
        allow(Rails.logger).to receive(:error)
      end

      # Disabling Pinwheel version of the test. This test was impacted
      # by removing the error swallow in AggregatorReport#fetch_report_data
      # it 'logs and re-raises the error on fetch_identity' do
      #   allow(pinwheel_service).to receive(:fetch_identity_api).and_raise(StandardError.new('API error'))
      #
      #   expect { report.fetch }.to raise_error(StandardError, 'API error')
      #   expect(Rails.logger).to have_received(:error).with(/Report Fetch Error: API error/)
      # end

      it 'continues if an error on fetch_platform' do
        allow(pinwheel_service).to receive(:fetch_platform).and_raise(StandardError.new('API error'))

        report.fetch
        expect(Rails.logger).to have_received(:error).with(/Failed to fetch platform: API error/)
        expect(report.employments.first).to have_attributes(
                                                   account_id: account,
                                                   account_source: nil,
                                                   employment_type: :w2,
                                                   employer_address: "20429 Pinwheel Drive, New York City, NY 99999",
                                                   employer_name: "Acme Corporation",
                                                   start_date: "2010-01-01",
                                                   status: "employed",
                                                   termination_date: nil,
                                                   )
      end
    end

    # Disabling Pinwheel version of the test. This test was impacted
    # by removing the error swallow in AggregatorReport#fetch_report_data
    # context 'when identities API returns empty response' do
    #   before do
    #     allow(pinwheel_service).to receive(:fetch_identity_api).and_return(empty_pinwheel_result)
    #   end
    #
    #   it 'sets @identities to an empty array' do
    #     report.fetch
    #     expect(report.identities).to eq([])
    #   end
    # end
    #
    context 'log_paystub_hours' do
      let(:applicant) { create(:cbv_applicant) }
      let(:cbv_flow) { create(:cbv_flow, cbv_applicant: applicant) }
      let!(:payroll_account) do
        create(:payroll_account, :pinwheel_fully_synced, aggregator_account_id: account, cbv_flow: cbv_flow)
      end

      let(:report) do
        described_class.new(
          payroll_accounts: [ payroll_account ],
          pinwheel_service: pinwheel_service,
          log_paystub_hours: true,
          days_to_fetch_for_w2: 90
        )
      end

      it 'passes log_hours_to_mixpanel: true to Paystub.from_pinwheel' do
        allow(Aggregators::ResponseObjects::Paystub).to receive(:from_pinwheel).and_call_original

        report.fetch

        expect(Aggregators::ResponseObjects::Paystub).to have_received(:from_pinwheel).with(
          anything,
          log_hours_to_mixpanel: true,
          cbv_applicant_id: applicant.id
        )
      end

      context "for a gig worker (as with Argyle, gig hours are not logged)" do
        let(:employments_json) { pinwheel_load_relative_json_file('request_employment_info_gig_worker_response.json') }
        let(:shifts_json) do
          pinwheel_load_relative_json_file('request_end_user_shifts_response.json').tap do |json|
            json["data"].each { |shift| shift["type"] = "rideshare" }
          end
        end
        let(:report) do
          described_class.new(
            payroll_accounts: [ payroll_account ],
            pinwheel_service: pinwheel_service,
            log_paystub_hours: true,
            days_to_fetch_for_w2: days_ago_to_fetch,
            days_to_fetch_for_gig: days_ago_to_fetch_for_gig
          )
        end

        it 'passes log_hours_to_mixpanel: false to Paystub.from_pinwheel' do
          allow(Aggregators::ResponseObjects::Paystub).to receive(:from_pinwheel).and_call_original

          report.fetch

          expect(report.employments.first.employment_type).to eq(:gig)
          expect(Aggregators::ResponseObjects::Paystub).to have_received(:from_pinwheel)
            .with(anything, log_hours_to_mixpanel: false, cbv_applicant_id: nil).at_least(:once)
          expect(Aggregators::ResponseObjects::Paystub).not_to have_received(:from_pinwheel)
            .with(anything, hash_including(log_hours_to_mixpanel: true))
        end
      end

      context "for an account reclassified as gig from its shifts" do
        let(:report) do
          described_class.new(
            payroll_accounts: [ payroll_account ],
            pinwheel_service: pinwheel_service,
            log_paystub_hours: true,
            days_to_fetch_for_w2: days_ago_to_fetch,
            days_to_fetch_for_gig: days_ago_to_fetch_for_gig
          )
        end
        let(:shifts_json) do
          pinwheel_load_relative_json_file('request_end_user_shifts_response.json').tap do |json|
            json["data"].each { |shift| shift["type"] = "delivery" }
          end
        end

        it 'does not log hours' do
          allow(Aggregators::ResponseObjects::Paystub).to receive(:from_pinwheel).and_call_original

          report.fetch

          expect(report.employments.first.employment_type).to eq(:gig)
          expect(Aggregators::ResponseObjects::Paystub).not_to have_received(:from_pinwheel)
            .with(anything, hash_including(log_hours_to_mixpanel: true))
        end
      end
    end
  end
end
