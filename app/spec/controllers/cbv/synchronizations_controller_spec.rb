require 'rails_helper'

RSpec.describe Cbv::SynchronizationsController do
  render_views

  let(:cbv_flow) { create(:cbv_flow, :invited) }
  let(:errored_jobs) { [] }
  let(:payroll_account) { create(:payroll_account, :pinwheel_fully_synced, with_errored_jobs: errored_jobs, cbv_flow: cbv_flow) }
  let(:nonexistent_id) { "nonexistent-id" }

  before do
    session[:cbv_flow_id] = cbv_flow.id
  end

  describe "#show" do
    context "when account exists" do
      it "redirects to the payment details page" do
        get :show, params: { user: { account_id: payroll_account.aggregator_account_id } }

        expect(response).to redirect_to(cbv_flow_payment_details_path(user: { account_id: payroll_account.aggregator_account_id }))
      end
    end

    context "when account doesn't exist" do
      it "renders the page" do
        get :show, params: { user: { account_id: nonexistent_id } }

        expect(response).to be_successful
        expect(response).to render_template(:show)
      end

      # the browser can arrive before Argyle's first webhook creates the account
      it "shows every indicator as loading straight away" do
        get :show, params: { user: { account_id: nonexistent_id } }

        statuses = Nokogiri::HTML(response.body).css(".synchronizations-indicator > span").map { |label| label.text.squish }
        expect(statuses).to eq([
          "Personal details, loading",
          "Income, loading",
          "Employment, loading",
          "Pay Stubs, loading"
        ])
        expect(Nokogiri::HTML(response.body).css("svg[data-controller='spinner-sync']").size).to eq(4)
      end
    end

    context "when account exists and is still syncing" do
      before do
        allow_any_instance_of(PayrollAccount::Pinwheel).to receive(:has_fully_synced?).and_return(false)
      end

      it "renders the header and guidance copy" do
        get :show, params: { user: { account_id: payroll_account.aggregator_account_id } }

        expect(response.body).to include(I18n.t("cbv.synchronizations.show.header"))
        expect(response.body).to include(I18n.t("cbv.synchronizations.status.typical_duration"))
        expect(response.body).to include(I18n.t("cbv.synchronizations.status.keep_window_open"))
      end

      it "renders the indicators in order: personal details, income, employment, paystubs" do
        get :show, params: { user: { account_id: payroll_account.aggregator_account_id } }

        # Visible label text only; the nested usa-sr-only status word is excluded.
        labels = Nokogiri::HTML(response.body).css(".synchronizations-indicator > span").map { |label| label.xpath("text()").text.strip }
        expect(labels).to eq(%w[identity income employment paystubs].map { |key|
          I18n.t("cbv.synchronizations.indicators.#{key}")
        })
      end

      it "gives each indicator a screen-reader status after its label" do
        get :show, params: { user: { account_id: payroll_account.aggregator_account_id } }

        # Pinwheel fully synced factory: the first three jobs succeeded, while paystubs
        # stays in progress because has_fully_synced? is stubbed false.
        statuses = Nokogiri::HTML(response.body).css(".synchronizations-indicator > span").map { |label| label.text.squish }
        expect(statuses).to eq([
          "Personal details, complete",
          "Income, complete",
          "Employment, complete",
          "Pay Stubs, loading"
        ])
      end

      it "makes each indicator label a polite, atomic live region" do
        get :show, params: { user: { account_id: payroll_account.aggregator_account_id } }

        labels = Nokogiri::HTML(response.body).css(".synchronizations-indicator > span")
        expect(labels.size).to eq(4)
        labels.each do |label|
          expect(label["aria-live"]).to eq("polite")
          expect(label["aria-atomic"]).to eq("true")
        end
      end

      it "attaches the spinner-sync controller to spinning indicators only" do
        get :show, params: { user: { account_id: payroll_account.aggregator_account_id } }

        # Only paystubs is still loading in this context (has_fully_synced? is stubbed false).
        spinners = Nokogiri::HTML(response.body).css("svg[data-controller='spinner-sync']")
        expect(spinners.size).to eq(1)
        expect(spinners.first["class"]).to include("rotate")
      end
    end
  end

  describe "#update" do
    it "does not fire tracking event if its for the polling purposes" do
      expect_any_instance_of(GenericEventTracker).not_to receive(:track)

      patch :update, params: { user: { account_id: payroll_account.aggregator_account_id } }
    end

    context "when account exists and is fully synced" do
      it "first shows every indicator as complete without redirecting" do
        patch :update, params: { user: { account_id: payroll_account.aggregator_account_id } }

        stream = Nokogiri::HTML(response.body).at_css("turbo-stream")
        expect(stream["method"]).to eq("morph")
        expect(response.body).not_to include("turbo-stream action=\"redirect\"")
        statuses = Nokogiri::HTML(response.body).css(".synchronizations-indicator > span").map { |label| label.text.squish }
        expect(statuses).to eq([
          "Personal details, complete",
          "Income, complete",
          "Employment, complete",
          "Pay Stubs, complete"
        ])
      end

      it "redirects to the payment details page on the next poll" do
        patch :update, params: { user: { account_id: payroll_account.aggregator_account_id } }
        patch :update, params: { user: { account_id: payroll_account.aggregator_account_id } }

        expect(response.body).to include("cbv/payment_details")
        expect(response.body).to include("turbo-stream action=\"redirect\"")
      end
    end

    context "when account exists but is not fully synced" do
      before do
        allow_any_instance_of(PayrollAccount::Pinwheel).to receive(:has_fully_synced?).and_return(false)
      end

      it "continues polling" do
        patch :update, params: { user: { account_id: payroll_account.aggregator_account_id } }

        expect(response.body).to include("turbo-frame id=\"synchronization\"")
      end

      it "morphs the status so spinners keep rotating in sync between polls" do
        patch :update, params: { user: { account_id: payroll_account.aggregator_account_id } }

        stream = Nokogiri::HTML(response.body).at_css("turbo-stream")
        expect(stream["action"]).to eq("replace")
        expect(stream["method"]).to eq("morph")
      end

      it "gives each indicator a stable id for morphing" do
        patch :update, params: { user: { account_id: payroll_account.aggregator_account_id } }

        ids = Nokogiri::HTML(response.body).css(".synchronizations-indicator").map { |indicator| indicator["id"] }
        expect(ids).to eq(%w[identity income employment paystubs].map { |key| "synchronizations-indicator-#{key}" })
      end
    end

    context "when account exists but paystubs synchronization fails" do
      let(:errored_jobs) { [ "paystubs" ] }

      it "redirects to the payment details page after showing the final state for one poll" do
        patch :update, params: { user: { account_id: payroll_account.aggregator_account_id } }
        expect(response.body).not_to include("turbo-stream action=\"redirect\"")

        patch :update, params: { user: { account_id: payroll_account.aggregator_account_id } }

        expect(response.body).to include("cbv/payment_details")
        expect(response.body).to include("turbo-stream action=\"redirect\"")
      end
    end

    context "when account doesn't exist" do
      it "continues polling" do
        patch :update, params: { user: { account_id: nonexistent_id } }

        expect(response.body).to include("turbo-frame id=\"synchronization\"")
      end

      it "keeps every indicator loading" do
        patch :update, params: { user: { account_id: nonexistent_id } }

        expect(Nokogiri::HTML(response.body).css("svg[data-controller='spinner-sync']").size).to eq(4)
      end
    end

    # the morph keeps the spinner nodes only if the wrapper's id doesn't change when the account appears
    it "gives the indicator group the same id before and after the account exists" do
      patch :update, params: { user: { account_id: nonexistent_id } }
      before_id = Nokogiri::HTML(response.body).at_css(".grid-row[id]")["id"]

      allow_any_instance_of(PayrollAccount::Pinwheel).to receive(:has_fully_synced?).and_return(false)
      patch :update, params: { user: { account_id: payroll_account.aggregator_account_id } }
      after_id = Nokogiri::HTML(response.body).at_css(".grid-row[id]")["id"]

      expect(before_id).to eq("synchronizations-indicators")
      expect(after_id).to eq(before_id)
    end

    context "when payroll_account is nil" do
      before do
        controller.instance_variable_set(:@payroll_account, nil)
      end

      it "renders partial and continues polling" do
        patch :update, params: { user: { account_id: nonexistent_id } }

        expect(response.body).to include("turbo-frame id=\"synchronization\"")
        expect(response.body).not_to include("synchronization_failures")
        expect(response).to render_template(partial: "_status")
      end
    end

    context "when argyle encounters 'accounts.update' system_error webhook" do
      let(:errored_jobs) { [ "accounts" ] }
      let(:payroll_account) { create(:payroll_account, :argyle_fully_synced, :argyle_system_error_encountered, with_errored_jobs: errored_jobs, cbv_flow: cbv_flow) }

      it "redirects to the synchronizations failures page" do
        patch :update, params: { user: { account_id: payroll_account.aggregator_account_id } }

        expect(response.body).to include("cbv/synchronization_failures")
        expect(response.body).to include("turbo-stream action=\"redirect\"")
      end
    end
  end

  describe "sync timeout" do
    let(:timeout) { described_class::SYNC_TIMEOUT }
    let(:payroll_account) { create(:payroll_account, :argyle_sync_in_progress, cbv_flow: cbv_flow) }
    let(:account_params) { { user: { account_id: payroll_account.aggregator_account_id } } }

    let(:mixpanel) { instance_double(GenericEventTracker, track: nil) }

    before do
      allow(NewRelic::EventLogger).to receive(:track)
      allow(GenericEventTracker).to receive(:new).and_return(mixpanel)
    end

    def redirected_to_failures?
      response.body.include?("turbo-stream action=\"redirect\"") && response.body.include?("cbv/synchronization_failures")
    end

    it "keeps polling just before the timeout" do
      get :show, params: account_params
      travel(timeout - 1.second) { patch :update, params: account_params }

      expect(redirected_to_failures?).to be false
      expect(NewRelic::EventLogger).not_to have_received(:track)
    end

    it "sends the applicant to the failure page once the timeout is reached" do
      get :show, params: account_params
      travel(timeout) { patch :update, params: account_params }

      expect(redirected_to_failures?).to be true
    end

    it "records ApplicantSyncTimedOut in New Relic and Mixpanel with what was missing" do
      create(:webhook_event, payroll_account: payroll_account, event_name: "accounts.connected", event_outcome: "success")
      get :show, params: account_params
      travel(timeout + 5.seconds) { patch :update, params: account_params }

      expected = hash_including(
        cbv_flow_id: cbv_flow.id,
        client_agency_id: cbv_flow.client_agency_id,
        timeout_seconds: timeout.to_i,
        wait_seconds: timeout.to_i + 5,
        payroll_account_found: true,
        aggregator_name: "argyle",
        accounts_status: "succeeded",
        paystubs_status: "in_progress",
        webhook_events_received: "accounts.connected"
      )
      expect(NewRelic::EventLogger).to have_received(:track).with(TrackEvent::ApplicantSyncTimedOut, expected).once
      expect(mixpanel).to have_received(:track).with(TrackEvent::ApplicantSyncTimedOut, anything, expected).once
    end

    it "times out even when no webhook ever arrived" do
      get :show, params: { user: { account_id: nonexistent_id } }
      travel(timeout) { patch :update, params: { user: { account_id: nonexistent_id } } }

      expect(redirected_to_failures?).to be true
      expect(NewRelic::EventLogger).to have_received(:track)
        .with(TrackEvent::ApplicantSyncTimedOut, hash_including(payroll_account_found: false))
    end

    it "measures from the first visit, so a reload does not restart the clock" do
      get :show, params: account_params
      travel(timeout - 1.minute) { get :show, params: account_params }
      travel(timeout) { patch :update, params: account_params }

      expect(redirected_to_failures?).to be true
    end

    it "restarts the clock for a different account" do
      other = create(:payroll_account, :argyle_sync_in_progress, cbv_flow: cbv_flow)
      get :show, params: account_params
      travel(timeout - 1.minute) do
        get :show, params: { user: { account_id: other.aggregator_account_id } }
      end
      travel(timeout) { patch :update, params: { user: { account_id: other.aggregator_account_id } } }

      expect(redirected_to_failures?).to be false
    end

    it "redirects a page load after the timeout too" do
      get :show, params: account_params
      travel(timeout) { get :show, params: account_params }

      expect(response).to redirect_to(cbv_flow_synchronization_failures_path)
      expect(NewRelic::EventLogger).to have_received(:track).once
    end

    it "marks the payroll account as failed and its report as not useful" do
      get :show, params: account_params
      travel(timeout) { patch :update, params: account_params }

      expect(payroll_account.reload).to have_attributes(synchronization_status: "failed", report_status: "not_useful")
    end

    it "reports the status the account had before it was marked failed" do
      get :show, params: account_params
      travel(timeout) { patch :update, params: account_params }

      expect(NewRelic::EventLogger).to have_received(:track)
        .with(TrackEvent::ApplicantSyncTimedOut, hash_including(synchronization_status: "in_progress"))
    end

    it "sends the applicant back to the failure page, without a second event, if they return to the sync page" do
      get :show, params: account_params
      travel(timeout) do
        patch :update, params: account_params
        get :show, params: account_params
      end

      expect(response).to redirect_to(cbv_flow_synchronization_failures_path)
      expect(NewRelic::EventLogger).to have_received(:track).once
      expect(mixpanel).to have_received(:track).with(TrackEvent::ApplicantSyncTimedOut, anything, anything).once
    end

    it "sends the events once when two polls reach the timeout" do
      get :show, params: account_params
      travel(timeout) do
        patch :update, params: account_params
        session[:sync_wait] = { "account" => controller.send(:sync_wait_key), "started_at" => (Time.current - timeout).to_i }
        patch :update, params: account_params
      end

      expect(redirected_to_failures?).to be true
      expect(NewRelic::EventLogger).to have_received(:track).once
    end

    it "starts a new clock after timing out with no account, so coming back shows the spinners again" do
      get :show, params: { user: { account_id: nonexistent_id } }
      travel(timeout) do
        patch :update, params: { user: { account_id: nonexistent_id } }
        get :show, params: { user: { account_id: nonexistent_id } }
      end

      expect(response).to be_successful
      expect(NewRelic::EventLogger).to have_received(:track).once
    end

    it "keeps a short digest of the account id in the session, not the id from the URL" do
      long_id = "a" * 5000
      get :show, params: { user: { account_id: long_id } }

      expect(session[:sync_wait]["account"].length).to eq(16)
      expect(session[:sync_wait].to_s).not_to include("aaaa")
    end

    context "when the account was already marked failed by a system error" do
      let(:payroll_account) { create(:payroll_account, :argyle_system_error_encountered, cbv_flow: cbv_flow) }

      it "goes to the failure page on load without a timeout event" do
        get :show, params: account_params

        expect(response).to redirect_to(cbv_flow_synchronization_failures_path)
        expect(NewRelic::EventLogger).not_to have_received(:track)
      end
    end

    context "when the sync has finished" do
      let(:payroll_account) { create(:payroll_account, :argyle_fully_synced, cbv_flow: cbv_flow) }

      it "goes on to payment details instead of timing out" do
        session[:sync_wait] = { "account" => Digest::SHA256.hexdigest(payroll_account.aggregator_account_id).first(16), "started_at" => (Time.current - timeout - 1.hour).to_i }
        patch :update, params: account_params
        patch :update, params: account_params

        expect(response.body).to include("cbv/payment_details")
        expect(NewRelic::EventLogger).not_to have_received(:track)
      end
    end
  end
end
