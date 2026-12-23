require 'rails_helper'

RSpec.describe PayrollAccount::Pinwheel, type: :model do
  let(:account_id) { SecureRandom.uuid }
  let(:supported_jobs) { %w[income paystubs employment] }
  let!(:cbv_flow) { create(:cbv_flow, :invited, pinwheel_token_id: "abc-def-ghi", client_agency_id: "sandbox") }
  let!(:payroll_account) do
    create(:payroll_account, cbv_flow: cbv_flow, aggregator_account_id: account_id, supported_jobs: supported_jobs)
  end

  def create_webhook_events(income_success: true, employment_success: true, paystubs_success: true, income_errored: false, shifts_success: false)
    if income_success
      create(:webhook_event, event_name: "income.added", payroll_account: payroll_account)
    elsif income_errored
      create(:webhook_event, event_name: "income.added", event_outcome: "error", payroll_account: payroll_account)
    end

    if employment_success
      create(:webhook_event, event_name: "employment.added", payroll_account: payroll_account)
    end

    if paystubs_success
      create(:webhook_event, event_name: "paystubs.added", sync_status: "complete", payroll_account: payroll_account)
    end

    if shifts_success
      create(:webhook_event, event_name: "shifts.added", payroll_account: payroll_account)
    end
  end

  describe "#has_fully_synced?" do
    context "when all supported_jobs have synced" do
      before do
        create_webhook_events
      end

      it "returns true" do
        expect(payroll_account).to have_fully_synced
      end
    end

    context "when income has not synced" do
      before do
        create_webhook_events(income_success: false)
      end

      it "returns false when income_synced_at is nil" do
        expect(payroll_account).not_to have_fully_synced
      end
    end

    context "when income is not supported" do
      let(:supported_jobs) { %w[paystubs employment] }

      before do
        create_webhook_events(income_success: false)
      end

      it "returns true when income_synced_at is nil" do
        expect(payroll_account).to have_fully_synced
      end
    end

    context "when shifts is supported" do
      let(:supported_jobs) { super() + %w[shifts] }

      it "is false before shifts.added webhook has arrived" do
        expect(payroll_account.has_fully_synced?).to be(false)
      end

      context "after the shifts.added webhook arrives" do
        before do
          create_webhook_events(shifts_success: true)
        end

        it "is true" do
          expect(payroll_account.has_fully_synced?).to be(true)
        end
      end

      context "when shifts arrive in stages" do
        before { create_webhook_events }

        def shifts_added(outcome: "success", sync_status: "in_progress", count: 5)
          create(:webhook_event, payroll_account: payroll_account, event_name: "shifts.added",
            event_outcome: outcome, sync_status: sync_status, item_count: count)
          payroll_account.reload
        end

        it "waits while Pinwheel is still collecting shifts" do
          shifts_added

          expect(payroll_account).not_to have_fully_synced
        end

        it "is true once the shifts sync is complete" do
          shifts_added
          shifts_added(sync_status: "complete", count: 20)

          expect(payroll_account).to have_fully_synced
        end

        it "keeps waiting when a stage finds no shifts but the sync is not complete" do
          shifts_added(count: 0)

          expect(payroll_account).not_to have_fully_synced
        end

        it "is true when the completed sync found no shifts" do
          shifts_added(sync_status: "complete", count: 0)

          expect(payroll_account).to have_fully_synced
        end

        it "is true when a later stage fails" do
          shifts_added
          shifts_added(outcome: "error")

          expect(payroll_account).to have_fully_synced
        end

        it "is true when a stage is left pending" do
          shifts_added(outcome: "pending")

          expect(payroll_account).to have_fully_synced
        end
      end
    end
  end

  describe "#job_succeeded?" do
    context "when job is supported" do
      it "returns false when income is supported but not yet synced" do
        expect(payroll_account).not_to be_job_succeeded('income')
      end

      context "after the job has succeeded" do
        before do
          create_webhook_events
        end

        it "returns true when income is supported and it succeeded" do
          expect(payroll_account).to be_job_succeeded('income')
        end
      end
    end

    context "when job is supported but it errored out" do
      before do
        create_webhook_events(income_success: false, income_errored: true)
      end

      it "returns false when income is supported but it errored out" do
        expect(payroll_account).not_to be_job_succeeded('income')
      end
    end

    context "when job is unsupported" do
      let(:supported_jobs) { super() - [ "income" ] }

      it "returns false" do
        expect(payroll_account).not_to be_job_succeeded('income')
      end
    end
  end

  describe "#job_status" do
    context "when the job's status is succeeded" do
      before do
        create_webhook_events
      end

      it "returns succeeded" do
        expect(payroll_account.job_status('income')).to eq(:succeeded)
      end
    end

    context "when the job's status is failed" do
      before do
        create_webhook_events(income_success: false, income_errored: true)
      end

      it "returns failed" do
        expect(payroll_account.job_status('income')).to eq(:failed)
      end
    end

    context "when the job has no events (either successful or errored)" do
      it "returns in_progress" do
        expect(payroll_account.job_status('income')).to eq(:in_progress)
      end
    end

    context "when status is unsupported" do
      let(:supported_jobs) { super() - [ "income" ] }

      it "returns unsupported" do
        expect(payroll_account.job_status('income')).to eq(:unsupported)
      end
    end
  end

  describe "paystubs sync" do
    let(:supported_jobs) { %w[paystubs] }
    let(:lookback_days) { { w2: 90, gig: 90 } }

    before do
      allow_any_instance_of(ClientAgencyConfig::ClientAgency).to receive(:pay_income_days).and_return(lookback_days)
    end

    # Pinwheel sends a milestone and a "paystubs.added" for each stage, with
    # no reliable way to tell which "paystubs.added" belongs to which stage.
    def milestone(name, outcome: "success", count: nil)
      create(:webhook_event, payroll_account: payroll_account, event_name: "paystubs.#{name}",
        event_outcome: outcome, item_count: count)
    end

    def paystubs_added(outcome: "success", sync_status: "in_progress", count: nil)
      create(:webhook_event, payroll_account: payroll_account, event_name: "paystubs.added",
        event_outcome: outcome, sync_status: sync_status, item_count: count)
    end

    def status
      payroll_account.reload.job_status("paystubs")
    end

    it "is in progress before any paystubs events arrive" do
      expect(status).to eq(:in_progress)
      expect(payroll_account).not_to have_fully_synced
    end

    it "is still in progress after every stage but the last, whatever the lookback" do
      milestone("seven_days_synced", count: 1)
      paystubs_added(count: 1)
      milestone("thirty_days_synced", count: 2)
      paystubs_added(count: 2)
      milestone("ninety_days_synced", count: 4)
      paystubs_added(count: 4)

      expect(status).to eq(:in_progress)
      expect(payroll_account).not_to have_fully_synced
    end

    it "does not succeed on 'fully synced' alone, because the paystubs may not be fetchable yet" do
      milestone("fully_synced", count: 9)
      expect(status).to eq(:in_progress)

      paystubs_added(sync_status: "complete", count: 9)
      expect(status).to eq(:succeeded)
      expect(payroll_account).to have_fully_synced
    end

    it "succeeds when the sync completes with the 30 and 90 day events skipped" do
      milestone("seven_days_synced", count: 1)
      paystubs_added(count: 1)
      expect(status).to eq(:in_progress)

      paystubs_added(count: 1, sync_status: "complete")
      expect(status).to eq(:succeeded)
    end

    it "succeeds on the complete event whatever order the events arrive in" do
      paystubs_added(count: 9, sync_status: "complete")
      milestone("seven_days_synced", count: 1)

      expect(status).to eq(:succeeded)
    end

    context "when a stage fails" do
      it "fails if no stage reaching back as far as the lookback had succeeded" do
        milestone("seven_days_synced", count: 1)
        paystubs_added(count: 1)
        milestone("thirty_days_synced", outcome: "error")

        expect(status).to eq(:failed)
        expect(payroll_account).to have_fully_synced
      end

      it "succeeds if the stage covering a 90 day lookback had already succeeded" do
        milestone("ninety_days_synced", count: 4)
        paystubs_added(count: 4)
        milestone("fully_synced", outcome: "error")

        expect(status).to eq(:succeeded)
      end

      context "when either lookback is longer than 90 days" do
        let(:lookback_days) { { w2: 90, gig: 182 } }

        it "fails, because the 90 day stage does not cover the lookback" do
          milestone("ninety_days_synced", count: 4)
          paystubs_added(count: 4)
          milestone("fully_synced", outcome: "error")

          expect(status).to eq(:failed)
        end
      end

      it "does not count an errored 'complete' event as the sync completing" do
        paystubs_added(outcome: "error", sync_status: "complete")

        expect(status).to eq(:failed)
      end
    end

    context "when no paystubs are found" do
      it "succeeds on the first stage's empty result" do
        milestone("seven_days_synced", count: 0)

        expect(status).to eq(:succeeded)
        expect(payroll_account).to have_fully_synced
      end

      it "keeps waiting when only a later stage is empty" do
        milestone("seven_days_synced", count: 2)
        paystubs_added(count: 2)
        milestone("thirty_days_synced", count: 0)
        paystubs_added(count: 0)

        expect(status).to eq(:in_progress)
      end

      it "keeps waiting on an empty 'paystubs.added' that isn't complete" do
        paystubs_added(count: 0)

        expect(status).to eq(:in_progress)
      end
    end

    context "when a stage is left pending" do
      it "fails, because the follow-up can take up to a day" do
        milestone("seven_days_synced", outcome: "pending")
        paystubs_added(outcome: "pending")

        expect(status).to eq(:failed)
        expect(payroll_account).to have_fully_synced
      end

      it "does not read a missing count on a failed first stage as 'no paystubs found'" do
        milestone("seven_days_synced", outcome: "error", count: nil)

        expect(status).to eq(:failed)
      end
    end

    context "when the platform does not support paystubs" do
      let(:supported_jobs) { %w[employment] }

      it "is unsupported" do
        expect(status).to eq(:unsupported)
      end
    end
  end

  describe "#necessary_jobs_succeeded?" do
    let!(:payroll_account) do
       create(:payroll_account, :pinwheel_fully_synced, with_errored_jobs: %w[income])
     end

    it "supports a case where they have no reported income so long as we can scan their identities for unemployment" do
         expect(payroll_account.necessary_jobs_succeeded?).to be(true)
       end
  end

  describe "#redact!" do
    it "updates the redacted_at timestamp" do
      expect { payroll_account.redact! }
        .to change { payroll_account.reload.redacted_at }
        .from(nil).to(within(1.second).of(Time.now))
    end
  end
end
