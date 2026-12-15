require "rails_helper"

RSpec.describe CbvFlowTransmissionJob, type: :job do
  let(:cbv_flow) do
    create(:cbv_flow,
      :invited,
      :with_argyle_account,
      consented_to_authorized_use_at: Time.current,
      confirmation_code: "SANDBOX001"
    )
  end
  let(:transmission) do
    create(:cbv_flow_transmission,
      cbv_flow: cbv_flow,
      method_type: :shared_email,
      configuration: { "email" => "caseworker@example.com" }
    )
  end
  let(:agency) { instance_double(ClientAgencyConfig::ClientAgency, id: "sandbox", transmission_methods: []) }
  let(:aggregator_report) { instance_double(Aggregators::AggregatorReports::AggregatorReport, paystubs: []) }
  let(:transmitter) { instance_double(Transmitters::SharedEmailTransmitter, deliver: "ok") }
  let(:fake_event_logger) { instance_double(GenericEventTracker, track: nil) }

  before do
    allow_any_instance_of(described_class).to receive(:agency_config).and_return({ "sandbox" => agency })
    allow_any_instance_of(described_class).to receive(:set_aggregator_report).and_return(aggregator_report)
    allow_any_instance_of(described_class).to receive(:event_logger).and_return(fake_event_logger)
    allow(Transmitters::SharedEmailTransmitter).to receive(:new).and_return(transmitter)
    allow(MatchAgencyNamesJob).to receive(:perform_later)
    allow(TransmissionCompleteWebhookJob).to receive(:perform_later)
  end

  it "marks the transmission succeeded and sets cbv_flow.transmitted_at on first success" do
    freeze_time do
      expect {
        described_class.new.perform(transmission.id)
      }.to change { cbv_flow.reload.transmitted_at }.from(nil).to(Time.current)

      expect(transmission.reload.succeeded?).to be(true)
      expect(transmission.succeeded_at).to eq(Time.current)
      expect(transmission.last_error).to be_nil
    end
  end

  it "does not overwrite transmitted_at or re-enqueue name matching when another method already succeeded" do
    original_time = 1.hour.ago
    cbv_flow.update!(transmitted_at: original_time)
    allow_any_instance_of(CbvApplicant).to receive(:agency_expected_names).and_return([ "SomeName" ])

    described_class.new.perform(transmission.id)

    expect(transmission.reload.succeeded?).to be(true)
    expect(cbv_flow.reload.transmitted_at).to be_within(1.second).of(original_time)
    expect(MatchAgencyNamesJob).not_to have_received(:perform_later)
  end

  it "never tracks ApplicantSharedIncomeSummary (Cbv::SubmitsController#update does, once)" do
    described_class.new.perform(transmission.id)

    expect(fake_event_logger).not_to have_received(:track).with("ApplicantSharedIncomeSummary", anything, anything)
  end

  describe "ReportDelivery and WebhookEventTriggered events" do
    let(:webhook_configuration) { { "webhook_url" => "https://example.com/webhook", "api_key" => "key", "contract_version" => "2" } }
    let(:webhook_transmission) do
      create(:cbv_flow_transmission, cbv_flow: cbv_flow, method_type: :webhook, configuration: webhook_configuration)
    end

    before do
      allow(Transmitters::WebhookTransmitter).to receive(:new)
        .and_return(instance_double(Transmitters::WebhookTransmitter, deliver: "ok"))
    end

    it "tracks ReportDelivery with the method for a delivery of the report" do
      described_class.new.perform(transmission.id)

      expect(fake_event_logger).to have_received(:track).with(
        "ReportDelivery",
        nil,
        hash_including(cbv_flow_id: cbv_flow.id, cbv_flow_transmission_id: transmission.id, transmission_method: "shared_email")
      ).once
      expect(fake_event_logger).not_to have_received(:track).with("WebhookEventTriggered", anything, anything)
    end

    it "tracks WebhookEventTriggered, not ReportDelivery, for the webhook" do
      described_class.new.perform(webhook_transmission.id)

      expect(fake_event_logger).to have_received(:track).with(
        "WebhookEventTriggered",
        nil,
        hash_including(
          cbv_flow_id: cbv_flow.id,
          transmission_method: "webhook",
          webhook_event_type: "ReportSubmission",
          webhook_contract_version: "2"
        )
      ).once
      expect(fake_event_logger).not_to have_received(:track).with("ReportDelivery", anything, anything)
    end

    context "when the webhook is on the legacy contract" do
      let(:webhook_configuration) { { "webhook_url" => "https://example.com/webhook", "api_key" => "key" } }

      it "records the webhook event as a ReportSubmission on contract 1" do
        described_class.new.perform(webhook_transmission.id)

        expect(fake_event_logger).to have_received(:track).with(
          "WebhookEventTriggered",
          nil,
          hash_including(webhook_event_type: "ReportSubmission", webhook_contract_version: "1")
        )
      end
    end

    it "tracks one event per method when the webhook and another method both deliver" do
      described_class.new.perform(webhook_transmission.id)
      described_class.new.perform(transmission.id)

      expect(fake_event_logger).to have_received(:track)
        .with("WebhookEventTriggered", nil, hash_including(webhook_event_type: "ReportSubmission")).once
      expect(fake_event_logger).to have_received(:track)
        .with("ReportDelivery", nil, hash_including(transmission_method: "shared_email")).once
    end

    it "tracks nothing again for a transmission that already succeeded" do
      transmission.update!(status: :succeeded, succeeded_at: Time.current)

      described_class.new.perform(transmission.id)

      expect(fake_event_logger).not_to have_received(:track)
    end

    it "tracks neither when delivery fails" do
      allow(transmitter).to receive(:deliver).and_raise("boom")

      expect { described_class.new.perform(transmission.id) }.to raise_error("boom")
      expect(fake_event_logger).not_to have_received(:track).with("ReportDelivery", anything, anything)
      expect(fake_event_logger).not_to have_received(:track).with("WebhookEventTriggered", anything, anything)
    end
  end

  it "rolls back the transmission update if stamping cbv_flow.transmitted_at fails" do
    allow_any_instance_of(CbvFlow).to receive(:update!).and_raise(ActiveRecord::StatementInvalid.new("boom"))

    expect {
      described_class.new.perform(transmission.id)
    }.to raise_error(ActiveRecord::StatementInvalid)

    expect(transmission.reload.succeeded?).to be(false)
    expect(cbv_flow.reload.transmitted_at).to be_nil
  end

  it "marks the transmission failed and re-raises so Shoryuken can retry" do
    allow(transmitter).to receive(:deliver).and_raise("wrong password")

    expect {
      described_class.new.perform(transmission.id)
    }.to raise_error("wrong password")

    expect(transmission.reload.failed?).to be(true)
    expect(transmission.last_error).to eq("wrong password")
    expect(cbv_flow.reload.transmitted_at).to be_nil
  end

  it "marks the transmission failed without re-raising when the partner rejects it as non-retryable" do
    error = Transmitters::WebhookTransmitter::NonRetryableResponseError.new("Unexpected response from agency: 400 Bad Request")
    allow(transmitter).to receive(:deliver).and_raise(error)
    allow(NewRelic::Agent).to receive(:record_custom_event)

    expect { described_class.perform_now(transmission.id) }.not_to raise_error

    expect(transmission.reload.failed?).to be(true)
    expect(transmission.last_error).to eq(error.message)
    expect(NewRelic::Agent).to have_received(:record_custom_event)
      .with("QueueJobFailed", hash_including(retryable: false))
  end

  it "tags New Relic with the partner and which transmission it is delivering" do
    allow(NewRelic::Agent).to receive(:add_custom_attributes)

    described_class.new.perform(transmission.id)

    expect(NewRelic::Agent).to have_received(:add_custom_attributes).with({
      client_agency_id: cbv_flow.client_agency_id,
      cbv_flow_id: cbv_flow.id,
      cbv_flow_transmission_id: transmission.id,
      transmission_method: "shared_email"
    })
  end

  it "is a no-op if the transmission already succeeded" do
    transmission.update!(status: :succeeded, succeeded_at: 1.hour.ago)

    described_class.new.perform(transmission.id)

    expect(transmitter).not_to have_received(:deliver) if transmitter.respond_to?(:deliver)
  end

  describe "TransmissionComplete webhook event" do
    def configure_webhook(configuration)
      allow(agency).to receive(:transmission_methods).and_return([
        ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "shared_email", configuration: {}),
        ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "webhook", configuration: configuration)
      ])
    end

    it "still tracks ReportDelivery when queuing the TransmissionComplete job fails" do
      configure_webhook({ "contract_version" => "2" })
      allow(TransmissionCompleteWebhookJob).to receive(:perform_later).and_raise("queue unavailable")

      expect { described_class.new.perform(transmission.id) }.to raise_error("queue unavailable")
      expect(fake_event_logger).to have_received(:track)
        .with("ReportDelivery", nil, hash_including(transmission_method: "shared_email"))
    end

    it "enqueues a TransmissionCompleteWebhookJob when the partner has a webhook method on contract_version 2" do
      configure_webhook({ "contract_version" => "2" })

      described_class.new.perform(transmission.id)

      expect(TransmissionCompleteWebhookJob).to have_received(:perform_later).with(transmission.id)
    end

    it "does not enqueue when the partner's webhook method is on the legacy contract" do
      configure_webhook({ "webhook_url" => "http://example.com" })

      described_class.new.perform(transmission.id)

      expect(TransmissionCompleteWebhookJob).not_to have_received(:perform_later)
    end

    it "does not enqueue when the partner has no webhook method configured" do
      described_class.new.perform(transmission.id)

      expect(TransmissionCompleteWebhookJob).not_to have_received(:perform_later)
    end

    it "decides from partner config, not from the flow's webhook transmission record" do
      create(:cbv_flow_transmission, cbv_flow: cbv_flow, method_type: :webhook, configuration: { "contract_version" => "2" })

      described_class.new.perform(transmission.id)

      expect(TransmissionCompleteWebhookJob).not_to have_received(:perform_later)
    end

    it "does not enqueue for the webhook transmission itself" do
      configure_webhook({ "webhook_url" => "http://example.com", "api_key" => "key", "contract_version" => "2" })
      webhook_transmission = create(:cbv_flow_transmission,
        cbv_flow: cbv_flow,
        method_type: :webhook,
        configuration: { "webhook_url" => "http://example.com", "api_key" => "key", "contract_version" => "2" }
      )
      allow(Transmitters::WebhookTransmitter).to receive(:new)
        .and_return(instance_double(Transmitters::WebhookTransmitter, deliver: "ok"))

      described_class.new.perform(webhook_transmission.id)

      expect(webhook_transmission.reload.succeeded?).to be(true)
      expect(TransmissionCompleteWebhookJob).not_to have_received(:perform_later)
    end

    it "does not enqueue when delivery fails" do
      configure_webhook({ "contract_version" => "2" })
      allow(transmitter).to receive(:deliver).and_raise("wrong password")

      expect { described_class.new.perform(transmission.id) }.to raise_error("wrong password")

      expect(TransmissionCompleteWebhookJob).not_to have_received(:perform_later)
    end
  end
end
