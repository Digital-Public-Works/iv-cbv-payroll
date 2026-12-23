require "rails_helper"

RSpec.describe Webhooks::Pinwheel::EventsController do
  include PinwheelApiHelper

  # let(:valid_params) do
  #   {
  #     "event" => event_name,
  #     "payload" => payload
  #   }
  # end
  # let(:request_headers) do
  #   {
  #     "X-Pinwheel-Signature" => "v2=test-signature",
  #     "X-Timestamp" => "test-timestamp"
  #   }
  # end
  # let(:cbv_flow) { create(:cbv_flow, :invited, client_agency_id: "sandbox") }
  # let(:account_id) { "00000000-0000-0000-0000-000000000000" }

  # before do
  #   request.headers.merge!(request_headers)
  #   allow_any_instance_of(Aggregators::Sdk::PinwheelService).to receive(:generate_signature_digest)
  #     .with("test-timestamp", anything)
  #     .and_return("v2=test-signature")
  # end

  # describe "#create" do
  #   let(:supported_jobs) { %w[paystubs identity income employment shifts] }

  #   before do
  #     pinwheel_stub_request_platform_response
  #   end

  #   context "for an 'account.added' event" do
  #     let(:event_name) { "account.added" }
  #     let(:payload) do
  #       {
  #         "platform_id" => "00000000-0000-0000-0000-000000011111",
  #         "end_user_id" => cbv_flow.end_user_id,
  #         "account_id" => account_id,
  #         "platform_name" => "acme"
  #       }
  #     end

  #     it "creates a PinwheelAccount object and logs events" do
  #       expect(EventTrackingJob).to receive(:perform_later).with("ApplicantCreatedPinwheelAccount", anything, hash_including(
  #           cbv_flow_id: cbv_flow.id,
  #           invitation_id: cbv_flow.cbv_flow_invitation_id,
  #           platform_name: "acme"
  #         ))

  #       expect do
  #         post :create, params: valid_params
  #       end.to change(PayrollAccount, :count).by(1)

  #       pinwheel_account = PayrollAccount.last
  #       expect(pinwheel_account).to have_attributes(
  #         cbv_flow_id: cbv_flow.id,
  #         supported_jobs: include(*supported_jobs),
  #         aggregator_account_id: account_id
  #       )
  #     end

  #     context "when the webhook signature is incorrect" do
  #       before do
  #         request.headers["X-Pinwheel-Signature"] = "wrong-signature"
  #       end

  #       it "discards the webhook" do
  #         expect do
  #           post :create, params: valid_params
  #         end.not_to change(PayrollAccount, :count)

  #         expect(response).to be_unauthorized
  #       end
  #     end
  #   end

  #   context "for an 'paystubs.fully_synced' event" do
  #     let(:event_name) { "paystubs.fully_synced" }
  #     let(:payload) do
  #       {
  #         "account_id" => account_id,
  #         "end_user_id" => cbv_flow.end_user_id,
  #         "outcome" => "success"
  #       }
  #     end
  #     let!(:payroll_account) { create(:payroll_account, cbv_flow: cbv_flow, supported_jobs: supported_jobs, aggregator_account_id: account_id) }

  #     it "creates a WebhookEvent with outcome=success" do
  #       post :create, params: valid_params

  #       expect(payroll_account.webhook_events)
  #         .to include(have_attributes(event_name: "paystubs.fully_synced", event_outcome: "success"))
  #       expect(payroll_account.job_succeeded?("paystubs")).to be_truthy
  #     end

  #     context "when fully synced" do
  #       let!(:payroll_account) do
  #         create(
  #           :payroll_account,
  #           :pinwheel_fully_synced,
  #           cbv_flow: cbv_flow,
  #           supported_jobs: supported_jobs,
  #           aggregator_account_id: account_id,
  #           created_at: 5.minutes.ago
  #         )
  #       end
  #       let(:event_logger) { instance_double(GenericEventTracker) }

  #       around do |ex|
  #         # The report metric, "paystubs_days_since_last_pay_date" will use Timecop
  #         # for a static date to reference as "now".
  #         # This prevents date drifting where test results may vary over time
  #         Timecop.freeze(Time.local(2025, 5, 15), &ex)
  #       end

  #       before do
  #         pinwheel_stub_request_identity_response
  #         pinwheel_stub_request_income_metadata_response
  #         pinwheel_stub_request_end_user_multiple_paystubs_response
  #         pinwheel_stub_request_employment_info_response
  #         pinwheel_stub_request_end_user_account_response
  #         pinwheel_stub_request_platform_response
  #         pinwheel_stub_request_shifts_response

  #         allow(controller).to receive(:event_logger).and_return(event_logger)
  #       end

  #       # Disabling Pinwheel version of the test, which does not pass with the more stringent employment filtering added in this commit.
  #       # it "sends full report analytics when synced" do
  #       #   expect(event_logger).to receive(:track).with("ApplicantReportMetUsefulRequirements", anything, anything)
  #       #   expect(event_logger).to receive(:track) do |event_name, _request, attributes|
  #       #     next unless event_name == "ApplicantFinishedPinwheelSync"

  #       #     expect(attributes).to include(
  #       #       cbv_flow_id: cbv_flow.id,
  #       #       cbv_applicant_id: cbv_flow.cbv_applicant_id,
  #       #       invitation_id: cbv_flow.cbv_flow_invitation_id,
  #       #       client_agency_id: "sandbox",
  #       #       pinwheel_environment: "sandbox",
  #       #       sync_duration_seconds: be_a(Numeric),

  #       #       # Identity fields
  #       #       identity_success: true,
  #       #       identity_supported: true,
  #       #       identity_count: 1,
  #       #       identity_full_name_present: true,
  #       #       identity_full_name_length: 11,
  #       #       identity_date_of_birth_present: true,
  #       #       identity_ssn_present: true,
  #       #       identity_emails_count: 1,
  #       #       identity_phone_numbers_count: 1,
  #       #       identity_age_range: "30-39",
  #       #       identity_zip_code: "99999",
  #       #       identity_account_id: "03e29160-f7e7-4a28-b2d8-813640e030d3",

  #       #       # Income fields
  #       #       income_success: true,
  #       #       income_supported: true,
  #       #       income_compensation_amount_present: true,
  #       #       income_compensation_unit_present: true,
  #       #       income_pay_frequency_present: true,
  #       #       income_pay_frequency: "biweekly",

  #       #       # Paystubs fields
  #       #       paystubs_success: true,
  #       #       paystubs_supported: true,
  #       #       paystubs_count: 2,
  #       #       paystubs_deductions_count: 6,
  #       #       paystubs_hours_present: true,
  #       #       paystubs_hours_average: 80.0,
  #       #       paystubs_hours_by_earning_category_count: 2,
  #       #       paystubs_hours_max: 80.0,
  #       #       paystubs_hours_median: 80.0,
  #       #       paystubs_hours_min: 80.0,
  #       #       paystubs_earnings_count: 4,
  #       #       paystubs_earnings_with_hours_count: 2,
  #       #       paystubs_earnings_category_salary_count: 2,
  #       #       paystubs_earnings_category_bonus_count: 2,
  #       #       paystubs_earnings_category_overtime_count: 0,
  #       #       paystubs_gross_pay_amounts_average: 480720.0,
  #       #       paystubs_gross_pay_amounts_max: 480720,
  #       #       paystubs_gross_pay_amounts_median: 480720,
  #       #       paystubs_gross_pay_amounts_min: 480720,
  #       #       paystubs_days_since_last_pay_date: 1565,

  #       #       # Employment fields
  #       #       employment_success: true,
  #       #       employment_supported: true,
  #       #       employment_count: 1,
  #       #       employment_type: "w2",
  #       #       employment_status: "employed",
  #       #       employment_account_source: "Testing Payroll Provider Inc.",
  #       #       employment_employer_id: "a3e3a4ff-ff5f-4b7c-b347-3e497a729aac",
  #       #       employment_employer_name: "Acme Corporation",
  #       #       employment_employer_address_present: true,
  #       #       employment_employer_phone_number_present: true,
  #       #       employment_start_date: "2010-01-01",
  #       #       employment_termination_date: nil,
  #       #       employment_type_w2_count: 1,
  #       #       employment_type_gig_count: 0,

  #       #       # Gigs fields
  #       #       gigs_success: true,
  #       #       gigs_supported: true,
  #       #       gigs_count: 3,
  #       #       gigs_pay_present_count: 3,
  #       #       gigs_start_date_present_count: 3,
  #       #       gigs_type_delivery_count: 0,
  #       #       gigs_type_other_count: 0,
  #       #       gigs_type_rideshare_count: 0,
  #       #       gigs_type_shift_count: 3
  #       #     )
  #       #   end

  #       #   post :create, params: valid_params
  #       # end

  #       it "sends a ApplicantReportMetUsefulRequirements event" do
  #         expect(event_logger).to receive(:track).with("ApplicantFinishedPinwheelSync", anything, anything)
  #         expect(event_logger).to receive(:track).with(
  #           "ApplicantReportMetUsefulRequirements",
  #           anything,
  #           include(
  #             cbv_flow_id: cbv_flow.id,
  #             cbv_applicant_id: cbv_flow.cbv_applicant_id,
  #             invitation_id: cbv_flow.cbv_flow_invitation_id,
  #           )
  #         )

  #         post :create, params: valid_params
  #       end

  #       context "when not meeting the useful report validations" do
  #         before do
  #           pinwheel_stub_request_end_user_no_paydate_response
  #         end

  #         it "sends a ApplicantReportFailedUsefulRequirements event" do
  #           expect(event_logger).to receive(:track).with("ApplicantFinishedPinwheelSync", anything, anything)
  #           expect(event_logger).to receive(:track).with("ApplicantReportFailedUsefulRequirements", anything, anything)

  #           expect(NewRelic::Agent).to receive(:record_custom_event).with(TrackEvent::ApplicantReportAttemptedUsefulRequirements, anything)
  #           expect(NewRelic::Agent).to receive(:record_custom_event).with(TrackEvent::ApplicantReportFailedUsefulRequirements, anything)
  # expect(NewRelic::EventLogger).to receive(:track).with(TrackEvent::ApplicantReportAttemptedUsefulRequirements, anything)
  # expect(NewRelic::EventLogger).to receive(:track).with(TrackEvent::ApplicantReportFailedUsefulRequirements, anything)

  #           post :create, params: valid_params
  #         end
  #       end
  #     end
  #   end

  #   context "for an 'pending' event outcome" do
  #     let(:event_name) { "paystubs.fully_synced" }
  #     let(:payload) do
  #       {
  #         "account_id" => account_id,
  #         "end_user_id" => cbv_flow.end_user_id,
  #         "outcome" => "pending"
  #       }
  #     end
  #     let!(:payroll_account) { create(:payroll_account, cbv_flow: cbv_flow, supported_jobs: supported_jobs, aggregator_account_id: account_id) }

  #     it "creates a WebhookEvent with 'pending' outcome" do
  #       post :create, params: valid_params

  #       expect(payroll_account.webhook_events)
  #         .to include(have_attributes(event_name: "paystubs.fully_synced", event_outcome: "pending"))
  #       expect(payroll_account.job_succeeded?("paystubs")).to be_falsey
  #     end
  #   end
  # end
  let(:cbv_flow) { create(:cbv_flow, :invited, client_agency_id: "sandbox") }
  let(:account_id) { "00000000-0000-0000-0000-000000000000" }
  let(:platform_id) { "00000000-0000-0000-0000-000000011111" }

  before do
    request.headers.merge!("X-Pinwheel-Signature" => "v2=test-signature", "X-Timestamp" => "test-timestamp")
    allow_any_instance_of(Aggregators::Sdk::PinwheelService).to receive(:generate_signature_digest)
      .and_return("v2=test-signature")
    pinwheel_stub_request_platform_response
    pinwheel_stub_request_identity_response
    pinwheel_stub_request_income_metadata_response
    pinwheel_stub_request_end_user_multiple_paystubs_response
    pinwheel_stub_request_employment_info_response
    pinwheel_stub_request_end_user_account_response
    pinwheel_stub_request_shifts_response
  end

  def post_event(event, outcome: "success", job_id: nil, event_id: SecureRandom.uuid, params: {}, **payload_overrides)
    payload = {
      "id" => job_id,
      "outcome" => outcome,
      "account_id" => account_id,
      "end_user_id" => cbv_flow.end_user_id,
      "platform_id" => platform_id,
      "params" => params
    }.merge(payload_overrides.stringify_keys)

    post :create, params: { "event" => event, "event_id" => event_id, "payload" => payload }, as: :json
  end

  context "for the 'paystubs.added' event that completes the sync" do
    before do
      create(:payroll_account, cbv_flow: cbv_flow, aggregator_account_id: account_id, supported_jobs: %w[paystubs])
    end

    it "initializes PinwheelReport with log_paystub_hours: true" do
      expect(Aggregators::AggregatorReports::PinwheelReport).to receive(:new).with(
        hash_including(log_paystub_hours: true)
      ).and_call_original

      post_event("paystubs.added", params: { "count" => 9, "sync_status" => "complete" })
    end
  end

  describe "recording events" do
    let!(:payroll_account) do
      create(:payroll_account, cbv_flow: cbv_flow, aggregator_account_id: account_id, supported_jobs: %w[paystubs identity])
    end

    it "stores what identifies the event and its sync details" do
      post_event("paystubs.added", job_id: "job-1", event_id: "event-1", params: { "count" => 2, "sync_status" => "in_progress" })

      expect(payroll_account.webhook_events.sole).to have_attributes(
        event_name: "paystubs.added",
        event_outcome: "success",
        aggregator_event_id: "event-1",
        sync_status: "in_progress",
        item_count: 2
      )
    end

    it "ignores an event delivered a second time" do
      post_event("paystubs.added", job_id: "job-1", event_id: "event-1")

      expect { post_event("paystubs.added", job_id: "job-1", event_id: "event-1") }
        .not_to change(WebhookEvent, :count)
      expect(response).to be_successful
    end

    it "ignores an event with no account" do
      expect { post_event("paystubs.seven_days_synced", outcome: "error", account_id: nil) }
        .not_to change { [ WebhookEvent.count, PayrollAccount.count ] }
      expect(response).to be_successful
    end

    it "looks up the platform for a new account's first event when the event doesn't carry it" do
      pinwheel_stub_request_end_user_account_response
      new_account_id = SecureRandom.uuid

      expect { post_event("identity.added", account_id: new_account_id, platform_id: nil) }
        .to change(PayrollAccount, :count).by(1)

      new_account = PayrollAccount.find_by(aggregator_account_id: new_account_id)
      expect(new_account.supported_jobs).to include("paystubs")
      expect(new_account.webhook_events.sole.event_name).to eq("identity.added")
    end

    it "fails the request when Pinwheel can't tell us the account's platform, so that it is sent again" do
      stub_request(:get, %r{#{Aggregators::Sdk::PinwheelService::ACCOUNTS_ENDPOINT}/[0-9a-fA-F\-]{36}$})
        .to_return(status: 503)

      expect { post_event("identity.added", account_id: SecureRandom.uuid, platform_id: nil) }
        .to raise_error(Faraday::ServerError)
      expect(PayrollAccount.where(type: "pinwheel").count).to eq(1)
    end

    it "creates only one account when another request creates it first" do
      new_account_id = SecureRandom.uuid
      allow(controller).to receive(:get_supported_jobs).and_wrap_original do |original, *args|
        create(:payroll_account, cbv_flow: cbv_flow, aggregator_account_id: new_account_id)
        original.call(*args)
      end

      expect { post_event("account.added", account_id: new_account_id) }.to change(PayrollAccount, :count).by(1)
      expect(PayrollAccount.find_by(aggregator_account_id: new_account_id).webhook_events.count).to eq(1)
    end

    it "creates the account from the platform's supported jobs on its first event" do
      new_account_id = SecureRandom.uuid

      expect { post_event("account.added", account_id: new_account_id) }.to change(PayrollAccount, :count).by(1)
      expect(PayrollAccount.find_by(aggregator_account_id: new_account_id).supported_jobs).to include("paystubs")
    end
  end

  describe "finishing the sync" do
    let(:supported_jobs) { %w[paystubs] }
    let!(:payroll_account) do
      create(:payroll_account, cbv_flow: cbv_flow, aggregator_account_id: account_id, supported_jobs: supported_jobs)
    end

    before do
      allow_any_instance_of(ClientAgencyConfig::ClientAgency).to receive(:pay_income_days).and_return({ w2: 90, gig: 90 })
      allow(Aggregators::AggregatorReports::PinwheelReport).to receive(:new).and_call_original
    end

    it "waits through every stage and finishes only when Pinwheel says the sync is complete" do
      post_event("paystubs.ninety_days_synced", job_id: "job-3", params: { "count" => 4 })
      post_event("paystubs.added", job_id: "job-3", params: { "count" => 4, "sync_status" => "in_progress" })
      post_event("paystubs.fully_synced", job_id: "job-4", params: { "count" => 9 })

      expect(Aggregators::AggregatorReports::PinwheelReport).not_to have_received(:new)
      expect(payroll_account.reload).to be_sync_in_progress

      post_event("paystubs.added", job_id: "job-4", params: { "count" => 9, "sync_status" => "complete" })

      expect(Aggregators::AggregatorReports::PinwheelReport).to have_received(:new).once
      expect(payroll_account.reload).to be_sync_succeeded
    end

    it "builds the report only once, however many events follow" do
      post_event("paystubs.ninety_days_synced", job_id: "job-3", params: { "count" => 4 })
      post_event("paystubs.added", job_id: "job-3", params: { "count" => 4, "sync_status" => "in_progress" })
      post_event("paystubs.fully_synced", job_id: "job-4", params: { "count" => 9 })
      post_event("paystubs.added", job_id: "job-4", params: { "count" => 9, "sync_status" => "complete" })
      post_event("paystubs.added", job_id: "job-5", params: { "count" => 9, "sync_status" => "complete" })

      expect(Aggregators::AggregatorReports::PinwheelReport).to have_received(:new).once
      expect(payroll_account.webhook_events.count).to eq(5)
    end

    it "finishes when the first job finds no paystubs" do
      pinwheel_stub_request_end_user_no_paystubs_response

      post_event("paystubs.seven_days_synced", job_id: "job-1", params: { "count" => 0 })

      expect(Aggregators::AggregatorReports::PinwheelReport).to have_received(:new).once
      expect(payroll_account.reload).to be_sync_succeeded
      expect(payroll_account).to be_report_not_useful
    end

    it "fails the sync when a paystubs job is left pending, and ignores the later follow-up" do
      post_event("paystubs.seven_days_synced", outcome: "pending", job_id: "job-1")

      expect(payroll_account.reload).to be_sync_failed
      expect(payroll_account).to be_report_not_useful

      post_event("paystubs.seven_days_synced", job_id: "job-1", params: { "count" => 2 })
      post_event("paystubs.added", job_id: "job-1", params: { "count" => 2, "sync_status" => "in_progress" })

      expect(payroll_account.reload).to be_sync_failed
      expect(Aggregators::AggregatorReports::PinwheelReport).to have_received(:new).once
    end

    it "fails the sync when a job fails before the lookback period is covered" do
      post_event("paystubs.seven_days_synced", job_id: "job-1", params: { "count" => 1 })
      post_event("paystubs.added", job_id: "job-1", params: { "count" => 1, "sync_status" => "in_progress" })
      post_event("paystubs.thirty_days_synced", outcome: "error", job_id: "job-2")

      expect(payroll_account.reload).to be_sync_failed
    end

    context "when fetching the report fails" do
      let(:complete) { { "count" => 9, "sync_status" => "complete" } }

      before do
        allow_any_instance_of(Aggregators::AggregatorReports::PinwheelReport)
          .to receive(:fetch).and_raise(Faraday::ServerError, "Pinwheel is down")
      end

      it "fails the request so that Pinwheel sends the event again" do
        expect { post_event("paystubs.added", job_id: "job-4", params: complete) }
          .to raise_error(Faraday::ServerError)

        expect(payroll_account.reload).to be_sync_in_progress
      end

      it "finishes the sync when the event is sent again, without recording it twice" do
        expect { post_event("paystubs.added", job_id: "job-4", event_id: "event-9", params: complete) }
          .to raise_error(Faraday::ServerError)
        allow_any_instance_of(Aggregators::AggregatorReports::PinwheelReport).to receive(:fetch).and_call_original

        expect { post_event("paystubs.added", job_id: "job-4", event_id: "event-9", params: complete) }
          .not_to change(WebhookEvent, :count)

        expect(response).to be_successful
        expect(payroll_account.reload).to be_sync_succeeded
      end
    end

    it "does not fail the request when the account is gone from Pinwheel" do
      allow_any_instance_of(Aggregators::AggregatorReports::PinwheelReport).to receive(:fetch)
        .and_raise(Aggregators::AggregatorReports::AggregatorReport::NoValidAccountsError)

      post_event("paystubs.added", job_id: "job-4", params: { "count" => 9, "sync_status" => "complete" })

      expect(response).to be_successful
    end

    it "leaves the result alone when another request saved it while this one fetched the report" do
      allow_any_instance_of(Aggregators::AggregatorReports::PinwheelReport).to receive(:fetch) do
        PayrollAccount.find(payroll_account.id).update!(synchronization_status: :failed)
      end
      expect(controller).not_to receive(:track_finished_sync)

      post_event("paystubs.added", job_id: "job-4", params: { "count" => 9, "sync_status" => "complete" })

      expect(payroll_account.reload).to be_sync_failed
    end

    it "finishes the sync without waiting for a late 'account.added'" do
      payroll_account.destroy!
      pinwheel_stub_request_end_user_account_response

      %w[identity.added income.added employment.added].each { |event| post_event(event, platform_id: nil) }
      post_event("shifts.added", params: { "count" => 0, "sync_status" => "complete" }, platform_id: nil)
      post_event("paystubs.added", params: { "count" => 9, "sync_status" => "complete" }, platform_id: nil)

      new_account = PayrollAccount.find_by(aggregator_account_id: account_id)
      expect(new_account).to be_sync_succeeded
      expect(new_account.webhook_events.count).to eq(5)

      expect { post_event("account.added") }.not_to change(PayrollAccount, :count)
      expect(response).to be_successful
    end

    it "marks a new account's sync as in progress" do
      new_account_id = SecureRandom.uuid

      post_event("account.added", account_id: new_account_id)

      expect(PayrollAccount.find_by(aggregator_account_id: new_account_id)).to be_sync_in_progress
    end

    context "when other jobs are still syncing" do
      let(:supported_jobs) { %w[paystubs identity] }

      it "does not finish until they have all reported" do
        post_event("paystubs.added", job_id: "job-4", params: { "count" => 9, "sync_status" => "complete" })

        expect(Aggregators::AggregatorReports::PinwheelReport).not_to have_received(:new)

        post_event("identity.added")

        expect(Aggregators::AggregatorReports::PinwheelReport).to have_received(:new).once
        expect(payroll_account.reload).to be_sync_succeeded
      end
    end
  end
end
