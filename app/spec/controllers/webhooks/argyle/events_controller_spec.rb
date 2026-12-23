require 'rails_helper'

RSpec.describe Webhooks::Argyle::EventsController, type: :controller do
  include ArgyleApiHelper

  let(:argyle_webhook) { class_double(Aggregators::Webhooks::Argyle) }

  # In a runtime scenario- the web client would send a POST request to /api/argyle/tokens
  # This does several things:
  #
  # @link /app/app/controllers/api/argyle_controller.rb
  #
  # 1. Retrieves the CbvFlow from the session
  # 2. Creates an Argyle user which returns an Argyle user "id" and "user_token"
  # 3. Updates the CbvFlow with the Argyle user "id" and "user_token"
  # 4. Returns the "user_token" to the web client which can
  #    be used to create an Argyle "Link" or open the Argyle modal
  before do
    allow(controller).to receive_messages(authorize_webhook: true, event_logger: double(track: true))
    allow(argyle_webhook).to receive_messages(verify_signature: true, get_webhook_event_jobs: [], get_webhook_event_outcome: :success, get_supported_jobs: Aggregators::Webhooks::Argyle.get_supported_jobs, get_webhook_events: Aggregators::Webhooks::Argyle.get_webhook_events)
  end

  shared_examples_for "receiving a webhook" do |event_type|
    let(:webhook_request) do
      create(
        :webhook_request,
        :argyle,
        event_type: event_type,
        argyle_user_id: cbv_flow.argyle_user_id
      )
    end

    it "creates a WebhookEvent with #{event_type}" do
      expect { post :create, params: webhook_request.payload }
        .to change(WebhookEvent, :count).by(1)
      expect(response).to have_http_status(:ok)
    end
  end

  describe 'POST #create' do
    let!(:cbv_flow) { create(:cbv_flow, :applicant_information_completed, argyle_user_id: "abc-def-ghi") }

    context 'with accounts.connected webhook' do
      it_behaves_like "receiving a webhook", "accounts.connected"
    end

    context 'with identities.added webhook' do
      it_behaves_like "receiving a webhook", "identities.added"
    end

    context 'with gigs.fully_synced webhook' do
      it_behaves_like "receiving a webhook", "gigs.fully_synced"
    end

    context 'with users.fully_synced webhook' do
      # The users.fully_synced webhook is the only one that requires the
      # payroll account to already have been created by a previous webhook.
      before do
        create(
          :payroll_account,
          :argyle,
          cbv_flow: cbv_flow,
          aggregator_account_id: webhook_request.argyle_account_id,
        )
      end

      it_behaves_like "receiving a webhook", "users.fully_synced"
    end

    context 'with paystubs.fully_synced webhook' do
      it_behaves_like "receiving a webhook", "paystubs.fully_synced"
    end
  end

  describe 'when receiving webhooks for a full Argyle sync' do
    let(:cbv_flow) { create(:cbv_flow, :applicant_information_completed, argyle_user_id: "abc-def-ghi") }
    # Use the account ID from the "sarah" fixture so pick_employment can find matching employments
    let(:argyle_account_id) { '01956d5f-cb8d-af2f-9232-38bce8531f58' }
    let(:fake_event_logger) { instance_double(GenericEventTracker) }

    # Instead of using "shared_examples_for" we're relying on a test helper method
    # since we cannot use "shared_examples_for" within the "it" test scope
    def process_webhook(event_type, variant: :connecting)
      webhook_request = create(
        :webhook_request,
        :argyle,
        argyle_user_id: cbv_flow.argyle_user_id,
        argyle_account_id: argyle_account_id,
        event_type: event_type,
        variant: variant
      ).payload

      post :create, params: webhook_request

      payroll_account = PayrollAccount.last
      webhook_event = payroll_account.webhook_events.last

      expect(webhook_event.event_name).to eq(event_type)
      expect(webhook_event.payroll_account.aggregator_account_id).to eq(payroll_account.aggregator_account_id)
    end

    around do |ex|
      # The report metric, "paystubs_days_since_last_pay_date" will use Timecop
      # for a static date to reference as "now".
      # This prevents date drifting where test results may vary over time
      Timecop.freeze(Time.local(2025, 5, 15), &ex)
    end

    before do
      allow_any_instance_of(Aggregators::Sdk::ArgyleService)
        .to receive(:fetch_identities_api)
        .and_return(argyle_load_relative_json_file("sarah", "request_identity.json"))
      allow_any_instance_of(Aggregators::Sdk::ArgyleService)
        .to receive(:fetch_paystubs_api)
        .and_return(argyle_load_relative_json_file("sarah", "request_paystubs.json"))
      allow_any_instance_of(Aggregators::Sdk::ArgyleService)
        .to receive(:fetch_gigs_api)
        .and_return(argyle_load_relative_json_file("bob", "request_gigs.json"))
      allow_any_instance_of(Aggregators::Sdk::ArgyleService)
        .to receive(:fetch_account_api)
              .and_return(argyle_load_relative_json_file("bob", "request_account.json"))
      allow(controller).to receive(:event_logger).and_return(fake_event_logger)
      allow(fake_event_logger).to receive(:track)
    end

    describe "prefilling applicant attributes from the sync" do
      def run_full_sync
        process_webhook("accounts.connected")
        process_webhook("identities.added")
        process_webhook("users.fully_synced")
        process_webhook("paystubs.fully_synced")
        process_webhook("gigs.fully_synced")
        PayrollAccount.last.reload
      end

      before do
        partner = PartnerConfig.find_by(partner_id: "sandbox")
        partner.partner_application_attributes.where(name: "first_name")
               .update_all(source_field: "identity.first_name")
        ClientAgencyConfig.reset!
        cbv_flow.cbv_applicant.update!(first_name: nil, last_name: nil)
      end

      it "fills a mapped attribute once the account has synced" do
        run_full_sync

        expect(cbv_flow.cbv_applicant.reload.first_name).to be_present
      end

      it "attributes it to the payroll provider, not the applicant" do
        run_full_sync
        applicant = cbv_flow.cbv_applicant.reload

        expect(applicant).not_to be_applicant_provided(:first_name)
        expect(applicant.provenance_for(:first_name)["source"]).to eq("payroll_provider")
      end

      it "does not overwrite a value that came in on the invitation" do
        cbv_flow.cbv_applicant.update!(first_name: "FromCaseworker")

        run_full_sync

        expect(cbv_flow.cbv_applicant.reload.first_name).to eq("FromCaseworker")
      end

      it "leaves unmapped attributes for the applicant to supply" do
        run_full_sync

        expect(cbv_flow.cbv_applicant.reload.last_name).to be_nil
      end
    end

    # The sync outcome and the report verdict are separate: the first is known the
    # moment the sync ends, the second can wait for data the applicant has yet to
    # give us.
    describe "sync status vs report verdict" do
      def run_full_sync
        process_webhook("accounts.connected")
        process_webhook("identities.added")
        process_webhook("users.fully_synced")
        process_webhook("paystubs.fully_synced")
        process_webhook("gigs.fully_synced")
        PayrollAccount.last.reload
      end

      it "does not re-fetch the report when duplicate webhooks arrive after the sync" do
        cbv_flow.update!(generic: true, applicant_information_completed_at: nil)
        cbv_flow.cbv_applicant.update!(first_name: nil, last_name: nil, case_number: nil, date_of_birth: nil)

        fetches = 0
        allow_any_instance_of(Aggregators::AggregatorReports::ArgyleReport)
          .to receive(:fetch).and_wrap_original { |m, *a| fetches += 1; m.call(*a) }

        run_full_sync
        expect(fetches).to eq(1)

        # The report verdict stays `unknown` while applicant data is outstanding,
        # so the short-circuit has to key off the sync outcome instead.
        process_webhook("paystubs.fully_synced")
        process_webhook("gigs.fully_synced")

        expect(fetches).to eq(1)
      end

      # The sync page marks an account failed when the applicant has waited too long.
      it "leaves an account failed when the rest of its webhooks arrive after the sync page timed out" do
        fetches = 0
        allow_any_instance_of(Aggregators::AggregatorReports::ArgyleReport)
          .to receive(:fetch).and_wrap_original { |m, *a| fetches += 1; m.call(*a) }

        process_webhook("accounts.connected")
        process_webhook("identities.added")
        PayrollAccount.last.update!(synchronization_status: :failed)

        process_webhook("users.fully_synced")
        process_webhook("paystubs.fully_synced")
        process_webhook("gigs.fully_synced")

        expect(PayrollAccount.last.reload).to have_attributes(synchronization_status: "failed", report_status: "not_useful")
        expect(fetches).to eq(0)
        expect(fake_event_logger).not_to have_received(:track).with(TrackEvent::ApplicantFinishedArgyleSync, anything, anything)
      end

      it "logs hours to Mixpanel once per sync: one event per W-2 paystub and one per report" do
        allow(MixpanelEventTrackingJob).to receive(:perform_later)

        run_full_sync
        # Duplicate webhooks after the sync must not log again.
        process_webhook("paystubs.fully_synced")

        # Sarah is a W-2 worker with 10 paystubs in the fixture.
        expect(MixpanelEventTrackingJob).to have_received(:perform_later)
          .with(TrackEvent::ArgylePaystubHours, anything, hash_including(cbv_applicant_id: cbv_flow.cbv_applicant_id)).exactly(10).times
        expect(MixpanelEventTrackingJob).to have_received(:perform_later)
          .with(TrackEvent::ArgyleReportHours, anything, hash_including(total_paystubs: 10, cbv_applicant_id: cbv_flow.cbv_applicant_id)).once
      end

      context "when the partner still has applicant information to collect" do
        let(:cbv_flow) do
          create(:cbv_flow, :generic, argyle_user_id: "abc-def-ghi",
                 cbv_applicant: create(:cbv_applicant, :blank))
        end

        it "marks the sync finished without waiting on the applicant" do
          expect(run_full_sync).to be_sync_succeeded
        end

        it "leaves the report verdict for the applicant-information step" do
          expect(run_full_sync).to be_report_unknown
        end
      end

      context "when there is nothing left to collect from the applicant" do
        it "decides both the sync and the report verdict straight away" do
          account = run_full_sync

          expect(account).to be_sync_succeeded
          expect(account).not_to be_report_unknown
        end
      end

      it "marks the report not useful when the necessary jobs did not succeed" do
        allow_any_instance_of(PayrollAccount::Argyle).to receive(:necessary_jobs_succeeded?).and_return(false)

        process_webhook("accounts.connected")
        process_webhook("identities.added")
        process_webhook("users.fully_synced")
        process_webhook("paystubs.fully_synced")
        process_webhook("gigs.fully_synced")
        account = PayrollAccount.last.reload

        expect(account).to be_sync_failed
        expect(account).to be_report_not_useful
      end

      it "saves neither status when deciding the verdict raises, so a later webhook retries" do
        process_webhook("accounts.connected")
        process_webhook("identities.added")
        process_webhook("users.fully_synced")
        process_webhook("paystubs.fully_synced")

        allow_any_instance_of(Aggregators::AccountReportService).to receive(:validate).and_raise("boom")
        expect { process_webhook("gigs.fully_synced") }.to raise_error("boom")

        account = PayrollAccount.last.reload
        expect(account).to be_sync_in_progress
        expect(account).to be_report_unknown

        allow_any_instance_of(Aggregators::AccountReportService).to receive(:validate).and_call_original
        process_webhook("gigs.fully_synced")

        account.reload
        expect(account).to be_sync_succeeded
        expect(account).to be_report_useful
      end

      # Argyle can report a system_error on accounts.updated during an ongoing
      # refresh, after the sync already succeeded with a useful report.
      it "marks a useful report not useful when a later system_error fails the sync" do
        process_webhook("accounts.connected")
        process_webhook("identities.added")
        process_webhook("users.fully_synced")
        process_webhook("paystubs.fully_synced")
        process_webhook("gigs.fully_synced")
        account = PayrollAccount.last
        expect(account.reload).to be_usable

        process_webhook("accounts.updated", variant: :system_error)

        account.reload
        expect(account).to be_sync_failed
        expect(account).to be_report_not_useful
        expect(account).not_to be_usable
        expect(cbv_flow.accounts_with_required_data).to be_empty
      end
    end

    it "results in a fully synced payroll account" do
      # Test each webhook in sequence
      expect do
        process_webhook("accounts.connected")
      end.to change(PayrollAccount, :count).by(1)

      payroll_account = PayrollAccount.last
      expect(payroll_account.sync_in_progress?).to be(true)

      process_webhook("identities.added")
      expect(payroll_account.webhook_events.count).to eq(2)

      process_webhook("users.fully_synced")
      expect(payroll_account.webhook_events.count).to eq(3)

      process_webhook("gigs.partially_synced")
      expect(payroll_account.webhook_events.count).to eq(4)

      process_webhook("paystubs.partially_synced")
      expect(payroll_account.webhook_events.count).to eq(5)

      # expect the PayrollAccount to be fully synced
      expect(payroll_account).to have_fully_synced
      expect(payroll_account.reload.sync_succeeded?).to be(true)
    end

    it "is fully synced even without the *.partially_synced events" do
      process_webhook("accounts.connected")
      process_webhook("identities.added")
      process_webhook("gigs.fully_synced")
      process_webhook("paystubs.fully_synced")
      process_webhook("users.fully_synced")

      payroll_account = PayrollAccount.last
      expect(payroll_account.has_fully_synced?).to be(true)
      expect(payroll_account.reload.sync_succeeded?).to be(true)
    end

    it 'tracks an ApplicantFinishedArgyleSync event' do
      process_webhook("accounts.connected")
      process_webhook("identities.added")
      process_webhook("users.fully_synced")
      process_webhook("gigs.partially_synced")

      expect(fake_event_logger).to receive(:track).with("ApplicantReceivedArgyleData", anything, anything)
      expect(fake_event_logger).to receive(:track) do |event_name, _request, attributes|
        expect(event_name).to eq("ApplicantFinishedArgyleSync")
        expect(attributes).to include(
          cbv_flow_id: cbv_flow.id,
          cbv_applicant_id: cbv_flow.cbv_applicant_id,
          client_agency_id: cbv_flow.client_agency_id,
          invitation_id: cbv_flow.cbv_flow_invitation_id,
          argyle_environment: "sandbox",
          sync_duration_seconds: be_a(Numeric),

          # Identity fields
          identity_success: true,
          identity_supported: true,
          identity_count: 1,
          identity_full_name_present: true,
          identity_full_name_length: 15,
          identity_date_of_birth_present: true,
          identity_ssn_present: true,
          identity_emails_count: 1,
          identity_phone_numbers_count: 1,
          identity_age_range: "40-49",
          identity_zip_code: "10281",
          identity_account_id: "01956d5f-cb8d-af2f-9232-38bce8531f58",

          # Income fields
          income_success: true,
          income_supported: true,
          income_compensation_amount_present: true,
          income_compensation_unit_present: true,
          income_pay_frequency_present: true,
          income_pay_frequency: "biweekly",
          income_base_pay_paystub_match: true,

          # Paystubs fields
          paystubs_success: true,
          paystubs_supported: true,
          paystubs_count: 10,
          paystubs_deductions_count: 17,
          paystubs_hours_average: 64.848,
          paystubs_hours_by_earning_category_count: 10,
          paystubs_hours_max: 83.04,
          paystubs_hours_median: 65.59,
          paystubs_hours_min: 51.87,
          paystubs_hours_present: true,
          paystubs_earnings_count: 33,
          paystubs_earnings_with_hours_count: 10,
          paystubs_earnings_type_base_count: 10,
          paystubs_earnings_type_bonus_count: 10,
          paystubs_earnings_type_overtime_count: 5,
          paystubs_earnings_type_commission_count: 8,
          paystubs_gross_pay_amounts_max: 192328,
          paystubs_gross_pay_amounts_min: 120139,
          paystubs_gross_pay_amounts_average: 152914.4,
          paystubs_gross_pay_amounts_median: 153103,
          paystubs_days_since_last_pay_date: 73,
          paystubs_employment_id_unique_count: 1,

          # Employment fields
          employment_success: true,
          employment_supported: true,
          employment_count: 1,
          employment_status: "employed",
          employment_type: "w2",
          employment_employer_name: "Whole Foods",
          employment_account_source: "argyle_sandbox",
          employment_employer_id: "item_000024123",
          employment_employer_address_present: true,
          employment_employer_phone_number_present: true,
          employment_start_date: "2022-08-08",
          employment_termination_date: nil,
          employment_type_w2_count: 1,
          employment_type_gig_count: 0,

          # Gigs fields
          gigs_success: true,
          gigs_supported: true,
          gigs_count: 50,
          gigs_duration_present_count: 40,
          gigs_earning_type_adjustment_count: 0,
          gigs_earning_type_incentive_count: 0,
          gigs_earning_type_offer_count: 0,
          gigs_earning_type_other_count: 0,
          gigs_earning_type_work_count: 50,
          gigs_pay_present_count: 50,
          gigs_mileage_present_count: 50,
          gigs_status_cancelled_count: 10,
          gigs_status_completed_count: 40,
          gigs_status_scheduled_count: 0,
          gigs_type_delivery_count: 0,
          gigs_type_hourly_count: 0,
          gigs_type_rideshare_count: 50,
          gigs_type_services_count: 0
        )
      end

      process_webhook("paystubs.partially_synced")
    end

    it 'tracks an ApplicantReportMetUsefulRequirements event' do
      process_webhook("accounts.connected")
      process_webhook("identities.added")
      process_webhook("users.fully_synced")
      process_webhook("gigs.partially_synced")

      expect(fake_event_logger).to receive(:track).with(
        "ApplicantReportMetUsefulRequirements",
        anything,
        include(
          cbv_flow_id: cbv_flow.id,
          cbv_applicant_id: cbv_flow.cbv_applicant_id,
          invitation_id: cbv_flow.cbv_flow_invitation_id,
        )
      ).once

      process_webhook("paystubs.partially_synced")
    end

    context "with multiple partially_synced events" do
      it "tracks only a single ApplicantFinishedArgyleSync event" do
        expect(fake_event_logger).to receive(:track).with("ApplicantFinishedArgyleSync", anything, anything).once
        expect(fake_event_logger).to receive(:track).with("ApplicantReceivedArgyleData", anything, anything)
        process_webhook("accounts.connected")
        process_webhook("identities.added")
        process_webhook("gigs.partially_synced")
        process_webhook("gigs.partially_synced", variant: :six_months)
        process_webhook("paystubs.partially_synced")
        process_webhook("paystubs.partially_synced", variant: :six_months)
        process_webhook("users.fully_synced")
      end

      it "tracks an ApplicantReceivedArgyleData event" do
        process_webhook("accounts.connected")
        process_webhook("identities.added")
        process_webhook("gigs.partially_synced")

        expect(fake_event_logger).to receive(:track) do |event_name, _request, attributes|
          expect(event_name).to eq("ApplicantReceivedArgyleData")
          expect(attributes).to include(
            cbv_flow_id: cbv_flow.id,
            cbv_applicant_id: cbv_flow.cbv_applicant_id,
            invitation_id: cbv_flow.cbv_flow_invitation_id,
            sync_duration_seconds: be_a(Numeric),
            sync_data: "ninety_days"
          )
        end
        process_webhook("paystubs.partially_synced")

        expect(fake_event_logger).to receive(:track) do |event_name, _request, attributes|
          expect(event_name).to eq("ApplicantReceivedArgyleData")
          expect(attributes).to include(
            cbv_flow_id: cbv_flow.id,
            cbv_applicant_id: cbv_flow.cbv_applicant_id,
            invitation_id: cbv_flow.cbv_flow_invitation_id,
            sync_data: "six_months",
            sync_duration_seconds: be_a(Numeric),
            sync_event: "paystubs.partially_synced"
          )
        end
        process_webhook("paystubs.partially_synced", variant: :six_months)

        expect(fake_event_logger).to receive(:track) do |event_name, _request, attributes|
          expect(event_name).to eq("ApplicantReceivedArgyleData")
          expect(attributes).to include(
            cbv_flow_id: cbv_flow.id,
            cbv_applicant_id: cbv_flow.cbv_applicant_id,
            invitation_id: cbv_flow.cbv_flow_invitation_id,
            sync_data: "fully_synced",
            sync_duration_seconds: be_a(Numeric),
            sync_event: "users.fully_synced"
          )
        end
        process_webhook("users.fully_synced")
      end
    end

    context "for a client agency with pay_income_days > 90 days" do
      before do
        allow(ClientAgencyConfig.instance[cbv_flow.client_agency_id])
          .to receive(:pay_income_days)
          .and_return({ w2: 182, gig: 182 })

        process_webhook("accounts.connected")
        process_webhook("identities.added")
        process_webhook("gigs.partially_synced")
        process_webhook("paystubs.partially_synced")
      end

      it "does not mark the sync completed with only 90 days of data" do
        payroll_account = PayrollAccount.last
        expect(payroll_account.synchronization_status).to eq("in_progress")
      end

      it "marks the sync completed after receiving enough data" do
        process_webhook("gigs.partially_synced", variant: :six_months)
        process_webhook("paystubs.partially_synced", variant: :six_months)

        payroll_account = PayrollAccount.last
        expect(payroll_account.synchronization_status).to eq("succeeded")
      end
    end

    it 'results in a sync failure after receiving "system_error" on accounts.updated' do
      expect(PayrollAccount.count).to eq(0)

      process_webhook("accounts.updated", variant: :connecting)
      process_webhook("accounts.connected")
      process_webhook("accounts.updated", variant: :connected)

      expect(PayrollAccount.count).to eq(1)
      payroll_account = PayrollAccount.last

      expect(fake_event_logger)
        .to receive(:track)
        .with("ApplicantEncounteredArgyleAccountSystemError", anything, anything).once

      process_webhook("accounts.updated", variant: :system_error)
      payroll_account.reload.webhook_events.reload

      expect(payroll_account.webhook_events.count).to eq(4)
      expect(payroll_account.job_status("accounts")).to eq(:failed)
      expect(payroll_account.sync_failed?).to equal(true)
      expect(payroll_account).not_to have_fully_synced
    end

    it 'tracks ApplicantEncounteredArgyleMFAInvalid on accounts.updated with invalid_mfa without failing the account' do
      process_webhook("accounts.updated", variant: :connecting)
      process_webhook("accounts.connected")
      process_webhook("accounts.updated", variant: :connected)

      payroll_account = PayrollAccount.last

      expect(fake_event_logger)
        .to receive(:track)
        .with("ApplicantEncounteredArgyleMFAInvalid", anything, hash_including(
          cbv_flow_id: cbv_flow.id,
          cbv_applicant_id: cbv_flow.cbv_applicant_id,
          "argyle.errorCode": "invalid_mfa"
        ))

      process_webhook("accounts.updated", variant: :invalid_mfa)
      payroll_account.reload

      expect(payroll_account.sync_failed?).to be(false)
    end


    context "when no identity records are returned from Argyle" do
      # Override to use the empty fixture's account ID
      let(:argyle_account_id) { 'empty-account-id' }

      before do
        # Use empty fixtures for all API calls to simulate no data returned
        allow_any_instance_of(Aggregators::Sdk::ArgyleService)
          .to receive(:fetch_identities_api)
                .and_return(argyle_load_relative_json_file("empty", "request_identity.json"))
        allow_any_instance_of(Aggregators::Sdk::ArgyleService)
          .to receive(:fetch_paystubs_api)
                .and_return(argyle_load_relative_json_file("empty", "request_paystubs.json"))
        allow_any_instance_of(Aggregators::Sdk::ArgyleService)
          .to receive(:fetch_gigs_api)
                .and_return(argyle_load_relative_json_file("empty", "request_gigs.json"))
        allow_any_instance_of(Aggregators::Sdk::ArgyleService)
          .to receive(:fetch_account_api)
                .and_return(argyle_load_relative_json_file("empty", "request_account.json"))
      end

      it 'tracks an ApplicantReportFailedUsefulRequirements event and marks the report unusable' do
        process_webhook("accounts.connected")
        process_webhook("identities.added")
        process_webhook("users.fully_synced")
        process_webhook("gigs.partially_synced")

        expect(fake_event_logger).to receive(:track).with("ApplicantReceivedArgyleData", anything, anything)
        expect(fake_event_logger).to receive(:track).with("ApplicantFinishedArgyleSync", anything, anything)
        expect(fake_event_logger).to receive(:track).with(
          "ApplicantReportFailedUsefulRequirements",
          anything,
          hash_including(
            cbv_flow_id: cbv_flow.id,
            cbv_applicant_id: cbv_flow.cbv_applicant_id,
            invitation_id: cbv_flow.cbv_flow_invitation_id,
            errors: include("No employments present")
          )
        )

        expect(NewRelic::EventLogger).to receive(:track).with(TrackEvent::ApplicantReportAttemptedUsefulRequirements, anything)
        expect(NewRelic::EventLogger).to receive(:track).with(TrackEvent::ApplicantReportFailedUsefulRequirements, anything)

        process_webhook("paystubs.partially_synced")

        # The sync itself completed; it is the report that is unusable.
        payroll_account = PayrollAccount.last.reload
        expect(payroll_account).to be_sync_succeeded
        expect(payroll_account).to be_report_not_useful
      end
    end

    context "when paystubs API returns an empty dataset" do
      before do
        # Override only the paystubs fixture to use the 'empty' variant
        allow_any_instance_of(Aggregators::Sdk::ArgyleService)
          .to receive(:fetch_paystubs_api)
                .and_return(argyle_load_relative_json_file("empty", "request_paystubs.json"))
      end

      it 'tracks an ApplicantFinishedArgyleSync event' do
        process_webhook("accounts.connected")
        process_webhook("identities.added")
        process_webhook("users.fully_synced")
        process_webhook("gigs.partially_synced")

        expect(fake_event_logger).to receive(:track).with("ApplicantReceivedArgyleData", anything, anything)
        expect(fake_event_logger).to receive(:track) do |event_name, _request, attributes|
          expect(event_name).to eq("ApplicantFinishedArgyleSync")
          expect(attributes).to include(
                                  cbv_flow_id: cbv_flow.id,
                                  cbv_applicant_id: cbv_flow.cbv_applicant_id,
                                  client_agency_id: cbv_flow.client_agency_id,
                                  invitation_id: cbv_flow.cbv_flow_invitation_id,
                                  argyle_environment: "sandbox",

                                  # Identity fields
                                  identity_success: true,
                                  identity_supported: true,
                                  identity_count: 1,
                                  identity_full_name_present: true,
                                  identity_full_name_length: 15,
                                  identity_date_of_birth_present: true,
                                  identity_ssn_present: true,
                                  identity_emails_count: 1,
                                  identity_phone_numbers_count: 1,
                                  identity_age_range: "40-49",
                                  identity_zip_code: "10281",
                                  identity_account_id: "01956d5f-cb8d-af2f-9232-38bce8531f58",

                                  # Income fields
                                  income_success: true,
                                  income_supported: true,
                                  income_compensation_amount_present: true,
                                  income_compensation_unit_present: true,
                                  income_pay_frequency_present: true,
                                  income_pay_frequency: "biweekly",

                                  # Paystubs fields
                                  paystubs_success: true,
                                  paystubs_supported: true,
                                  paystubs_count: 0,
                                  paystubs_deductions_count: 0,
                                  paystubs_hours_average: 0.0,
                                  paystubs_hours_by_earning_category_count: 0,
                                  paystubs_hours_max: 0,
                                  paystubs_hours_median: 0,
                                  paystubs_hours_min: 0,
                                  paystubs_hours_present: false,
                                  paystubs_earnings_count: 0,
                                  paystubs_earnings_with_hours_count: 0,
                                  paystubs_earnings_type_base_count: 0,
                                  paystubs_earnings_type_bonus_count: 0,
                                  paystubs_earnings_type_overtime_count: 0,
                                  paystubs_earnings_type_commission_count: 0,
                                  paystubs_gross_pay_amounts_max: 0,
                                  paystubs_gross_pay_amounts_min: 0,
                                  paystubs_gross_pay_amounts_average: 0.0,
                                  paystubs_gross_pay_amounts_median: 0,
                                  paystubs_days_since_last_pay_date: nil,

                                  # Employment fields
                                  employment_success: true,
                                  employment_supported: true,
                                  employment_status: "employed",
                                  employment_type: "w2",
                                  employment_employer_name: "Whole Foods",
                                  employment_account_source: "argyle_sandbox",
                                  employment_employer_id: "item_000024123",
                                  employment_employer_address_present: false,
                                  employment_employer_phone_number_present: true,
                                  employment_start_date: "2022-08-08",
                                  employment_termination_date: nil,
                                  employment_type_w2_count: 1,
                                  employment_type_gig_count: 0,

                                  # Gigs fields
                                  gigs_success: true,
                                  gigs_supported: true,
                                  gigs_count: 50,
                                  gigs_duration_present_count: 40,
                                  gigs_earning_type_adjustment_count: 0,
                                  gigs_earning_type_incentive_count: 0,
                                  gigs_earning_type_offer_count: 0,
                                  gigs_earning_type_other_count: 0,
                                  gigs_earning_type_work_count: 50,
                                  gigs_pay_present_count: 50,
                                  gigs_mileage_present_count: 50,
                                  gigs_status_cancelled_count: 10,
                                  gigs_status_completed_count: 40,
                                  gigs_status_scheduled_count: 0,
                                  gigs_type_delivery_count: 0,
                                  gigs_type_hourly_count: 0,
                                  gigs_type_rideshare_count: 50,
                                  gigs_type_services_count: 0
                                )
        end

        process_webhook("paystubs.partially_synced")
      end
    end
  end

  describe 'when receiving webhooks to remove an Argyle Account' do
    let(:cbv_flow) { create(:cbv_flow, :applicant_information_completed, argyle_user_id: "abc-def-ghi") }
    # Use the account ID from the "sarah" fixture so pick_employment can find matching employments
    let(:argyle_account_id) { '01956d5f-cb8d-af2f-9232-38bce8531f58' }
    let(:fake_event_logger) { instance_double(GenericEventTracker) }

    before do
      allow(controller).to receive(:event_logger).and_return(fake_event_logger)
      allow(fake_event_logger).to receive(:track)
    end

    # Instead of using "shared_examples_for" we're relying on a test helper method
    # since we cannot use "shared_examples_for" within the "it" test scope
    def process_webhook(event_type, variant: :connecting, expected_last_event_type: event_type, verify_webhook_event: true)
      webhook_request = create(
        :webhook_request,
        :argyle,
        argyle_user_id: cbv_flow.argyle_user_id,
        argyle_account_id: argyle_account_id,
        event_type: event_type,
        variant: variant
      ).payload

      post :create, params: webhook_request

      return unless verify_webhook_event

      payroll_account = PayrollAccount.last
      webhook_event = payroll_account.webhook_events.last

      expect(webhook_event.event_name).to eq(expected_last_event_type)
      expect(webhook_event.payroll_account.aggregator_account_id).to eq(payroll_account.aggregator_account_id)
    end

    it 'decreases the number of payroll accounts on accounts.removed' do
      expect(PayrollAccount.count).to eq(0)
      expect(PayrollAccount.with_discarded.count).to eq(0)

      process_webhook("accounts.updated", variant: :connecting)
      process_webhook("accounts.connected")

      expect(PayrollAccount.count).to eq(1)
      expect(PayrollAccount.with_discarded.count).to eq(1)

      process_webhook("accounts.removed", expected_last_event_type: "accounts.connected", verify_webhook_event: false)

      expect(PayrollAccount.with_discarded.count).to eq(1)
      expect(PayrollAccount.count).to eq(0)
      payroll_account = PayrollAccount.with_discarded.last

      expect(payroll_account.discarded?).to equal(true)
    end

    it 'tracks an ApplicantRemovedArgyleAccount event' do
      expect(fake_event_logger).to receive(:track).with(
        TrackEvent::ApplicantRemovedArgyleAccount,
        anything,
        hash_including(
          cbv_flow_id: cbv_flow.id,
          cbv_applicant_id: cbv_flow.cbv_applicant_id,
          client_agency_id: cbv_flow.client_agency_id,
          invitation_id: cbv_flow.cbv_flow_invitation_id,
          sync_event: "accounts.removed"
        )
      )

      process_webhook("accounts.updated", variant: :connecting)
      process_webhook("accounts.connected")
      process_webhook("accounts.removed", expected_last_event_type: "accounts.connected", verify_webhook_event: false)
    end
  end

  # The outer `before` in this file stubs #authorize_webhook wholesale, so the
  # guard itself is otherwise untested. These exercise it for real.
  describe '#authorize_webhook' do
    let!(:cbv_flow) { create(:cbv_flow, argyle_user_id: "webhook-auth-user") }
    let(:subscribed_event) { "accounts.connected" }
    let(:unsubscribed_event) { "not.an.event.we.subscribe.to" }

    before do
      allow(controller).to receive(:authorize_webhook).and_call_original
      # Isolate the guard's control flow from partner/environment secret lookup.
      allow(controller).to receive(:argyle_for)
        .and_return(instance_double(Aggregators::Sdk::ArgyleService, webhook_secret: "test_webhook_secret"))
    end

    def post_webhook(event, signature: nil, user: cbv_flow.argyle_user_id)
      request.headers["X-Argyle-Signature"] = signature if signature
      post :create, params: {
        "event" => event,
        "data" => { "user" => user, "account" => SecureRandom.uuid }
      }
    end

    it "rejects a request that omits the signature header rather than raising" do
      # secure_compare raises NoMethodError on nil, which surfaced as a 500.
      expect { post_webhook(subscribed_event) }.not_to raise_error
      expect(response).to have_http_status(:unauthorized)
    end

    it "rejects a request whose signature does not match" do
      post_webhook(subscribed_event, signature: "not-the-right-digest")

      expect(response).to have_http_status(:unauthorized)
    end

    it "sends exactly one response when a request is both wrongly signed and unsubscribed" do
      # Regression: both guards rendered without returning, so an unsubscribed
      # event with a bad signature rendered twice and raised
      # AbstractController::DoubleRenderError -- a 500 any unauthenticated caller
      # could trigger. The signature must be present but wrong to reach the
      # second guard.
      expect {
        post_webhook(unsubscribed_event, signature: "not-the-right-digest")
      }.not_to raise_error

      expect(response).to have_http_status(:unauthorized)
      expect(JSON.parse(response.body)).to eq("error" => "Invalid signature")
    end

    context "with a valid signature" do
      before do
        allow(Aggregators::Webhooks::Argyle).to receive(:verify_signature).and_return(true)
      end

      it "acknowledges but ignores an event we do not subscribe to" do
        post_webhook(unsubscribed_event, signature: "a-valid-digest")

        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to eq("info" => "Unhandled webhook")
      end

      it "lets a subscribed event through to the action" do
        post_webhook(subscribed_event, signature: "a-valid-digest")

        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to eq("status" => "ok")
      end
    end

    context "when no CbvFlow matches the argyle user id" do
      it "acknowledges the webhook without reaching signature verification" do
        expect(Aggregators::Webhooks::Argyle).not_to receive(:verify_signature)

        post_webhook(subscribed_event, signature: "a-valid-digest", user: "no-such-argyle-user")

        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to eq("status" => "ok")
      end
    end
  end
end
