require "rails_helper"

RSpec.describe TransmissionCompleteWebhookJob, type: :job do
  let(:succeeded_at) { Time.find_zone("UTC").local(2026, 5, 13, 18, 4, 11) }
  let(:cbv_applicant) { create(:cbv_applicant, partner_identifier: "12345") }
  let(:cbv_flow) do
    create(:cbv_flow,
      cbv_applicant: cbv_applicant,
      consented_to_authorized_use_at: Time.find_zone("UTC").local(2026, 5, 13, 14, 30),
      confirmation_code: "ABC123"
    )
  end
  let(:webhook_url) { "http://fake-state.api.gov/api/v1/income-report" }
  let(:api_key) { "test-webhook-api-key" }
  let(:webhook_configuration) { { "webhook_url" => webhook_url, "api_key" => api_key, "contract_version" => "2" } }
  let(:transmission_methods) do
    [
      ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "sftp", configuration: { "path_prefix" => "upload" }),
      ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "webhook", configuration: webhook_configuration)
    ]
  end
  let(:agency) do
    instance_double(ClientAgencyConfig::ClientAgency, id: "new-partner", timezone: "America/New_York", transmission_methods: transmission_methods)
  end
  let(:transmission) do
    create(:cbv_flow_transmission,
      cbv_flow: cbv_flow,
      method_type: :sftp,
      status: :succeeded,
      succeeded_at: succeeded_at,
      configuration: { "path_prefix" => "upload" }
    )
  end

  # WebMock may evaluate a `with` block more than once per request, so keep only
  # the last request seen and count deliveries with have_requested.
  let(:captured) { {} }
  let(:sent_body) { JSON.parse(captured[:request].body) }

  before do
    allow_any_instance_of(described_class).to receive(:agency_config).and_return({ cbv_flow.client_agency_id => agency })
    stub_request(:post, webhook_url)
      .with { |req| captured[:request] = req; true }
      .to_return(status: 200, body: '{"status": "ok"}')
  end

  describe "WebhookEventTriggered event" do
    let(:fake_event_logger) { instance_double(GenericEventTracker, track: nil) }

    before do
      allow_any_instance_of(described_class).to receive(:event_logger).and_return(fake_event_logger)
    end

    it "is tracked with the event type and the delivery it announced" do
      described_class.new.perform(transmission.id)

      expect(fake_event_logger).to have_received(:track).with(
        "WebhookEventTriggered",
        nil,
        hash_including(
          cbv_flow_id: cbv_flow.id,
          completed_cbv_flow_transmission_id: transmission.id,
          seconds_since_shared: kind_of(Integer),
          webhook_event_type: "TransmissionComplete",
          webhook_contract_version: "2"
        )
      ).once
      expect(fake_event_logger).to have_received(:track)
        .with("WebhookEventTriggered", nil, hash_excluding(:cbv_flow_transmission_id, :transmission_method, :completed_transmission_method))
    end

    it "is not tracked when the partner rejects the event" do
      stub_request(:post, webhook_url).to_return(status: 500, body: "nope")

      expect { described_class.new.perform(transmission.id) }.to raise_error(RuntimeError)
      expect(fake_event_logger).not_to have_received(:track)
    end
  end

  it "posts a signed TransmissionComplete event to the partner's configured webhook" do
    described_class.new.perform(transmission.id)

    expect(a_request(:post, webhook_url)).to have_been_made.once
    request = captured[:request]
    expect(sent_body).to eq(
      "event_type" => "TransmissionComplete",
      "confirmation_code" => "ABC123",
      "transmission_method" => "sftp",
      "uri" => "upload/VMI_00012345_20260513_ConfABC123.pdf",
      "completed_at" => "2026-05-13T18:04:11Z"
    )
    expect(request.headers["X-Vmi-Confirmation-Code"]).to eq("ABC123")
    expect(request.headers.keys.map(&:downcase)).not_to include("x-vmi-api-key")
    expect(JsonApiSignature.verify(
      request.body,
      request.headers["X-Vmi-Timestamp"],
      request.headers["X-Vmi-Signature"],
      api_key
    )).to be(true)
  end

  it "uses the S3 object key as the uri, with no path_prefix when none is configured" do
    transmission.update!(method_type: :s3, configuration: {})

    described_class.new.perform(transmission.id)

    expect(sent_body).to include(
      "transmission_method" => "s3",
      "uri" => "VMI_00012345_20260513_ConfABC123.tar.gz"
    )
  end

  it "uses the encrypted S3 object key as the uri when the transmission had a public_key" do
    transmission.update!(method_type: :s3, configuration: { "path_prefix" => "inbox", "public_key" => "KEY" })

    described_class.new.perform(transmission.id)

    expect(sent_body).to include(
      "transmission_method" => "s3",
      "uri" => "inbox/VMI_00012345_20260513_ConfABC123.tar.gz.gpg"
    )
  end

  it "sends a null uri for methods that do not produce a file" do
    transmission.update!(method_type: :shared_email, configuration: { "email" => "caseworker@example.com" })

    described_class.new.perform(transmission.id)

    expect(sent_body).to include(
      "transmission_method" => "shared_email",
      "uri" => nil
    )
  end

  context "when the partner has no webhook method configured" do
    let(:transmission_methods) do
      [ ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "sftp", configuration: { "path_prefix" => "upload" }) ]
    end

    it "does nothing" do
      described_class.new.perform(transmission.id)

      expect(a_request(:post, webhook_url)).not_to have_been_made
    end
  end

  it "does nothing when the partner's webhook method is on the legacy contract" do
    webhook_configuration.delete("contract_version")

    described_class.new.perform(transmission.id)

    expect(a_request(:post, webhook_url)).not_to have_been_made
  end

  it "tags New Relic with the partner and the completed transmission it is announcing" do
    allow(NewRelic::Agent).to receive(:add_custom_attributes)

    described_class.new.perform(transmission.id)

    expect(NewRelic::Agent).to have_received(:add_custom_attributes).with({
      client_agency_id: cbv_flow.client_agency_id,
      cbv_flow_id: cbv_flow.id,
      completed_cbv_flow_transmission_id: transmission.id,
      completed_transmission_method: "sftp"
    })
  end

  it "raises on a non-success response so Shoryuken can retry" do
    stub_request(:post, webhook_url).to_return(status: 503, body: "Service Unavailable")
    allow(Rails.logger).to receive(:error)

    expect { described_class.new.perform(transmission.id) }.to raise_error(/Unexpected response from agency: 503/)
  end
end
