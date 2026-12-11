require "rails_helper"

RSpec.describe Transmitters::WebhookTransmitter do
  subject { described_class.new(cbv_flow, mock_client_agency, aggregator_report, transmission_method_configuration) }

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

  let(:webhook_url) { "http://fake-state.api.gov/api/v1/webhook" }
  let(:api_key) { "test-webhook-api-key" }
  let(:transmission_method_configuration) do
    {
      "webhook_url" => webhook_url,
      "api_key" => api_key
    }
  end

  let(:mock_client_agency) do
    instance_double(ClientAgencyConfig::ClientAgency, include_full_ssn: false, include_direct_deposit_last_4: false)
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
    allow(Rails.logger).to receive(:error)
  end


  describe ".tracking_attributes" do
    it "uses the event type on the events contract" do
      expect(described_class.tracking_attributes({ "contract_version" => "2" }, "TransmissionComplete"))
        .to eq(webhook_event_type: "TransmissionComplete", webhook_contract_version: "2")
    end

    it "records ReportSubmission on the legacy contract" do
      expect(described_class.tracking_attributes({ "contract_version" => "1" }, "ReportSubmission"))
        .to eq(webhook_event_type: "ReportSubmission", webhook_contract_version: "1")
    end

    it "treats a missing contract_version as the legacy contract" do
      expect(described_class.tracking_attributes({}, "ReportSubmission"))
        .to eq(webhook_event_type: "ReportSubmission", webhook_contract_version: "1")
    end
  end

  describe "#deliver" do
    context "when agency responds with 200" do
      before do
        stub_request(:post, webhook_url).to_return(status: 200, body: '{"status": "ok"}')
      end

      it "returns ok" do
        expect(subject.deliver).to eq("ok")
      end

      it "sends correct X-VMI headers" do
        freeze_time do
          expected_timestamp = Time.now.to_i.to_s

          stub = stub_request(:post, webhook_url)
            .with(headers: {
              "X-VMI-Timestamp" => expected_timestamp,
              "X-VMI-API-Key" => api_key,
              "X-VMI-Confirmation-Code" => "WEBHOOK123",
              "Content-Type" => "application/json"
            })
            .to_return(status: 200, body: '{"status": "ok"}')

          subject.deliver
          expect(stub).to have_been_requested
        end
      end

      it "sends a JSON body with report_metadata, client_information, and employment_records" do
        stub = stub_request(:post, webhook_url)
          .with { |request|
            body = JSON.parse(request.body)
            body.key?("report_metadata") &&
              body.key?("client_information") &&
              body.key?("employment_records")
          }
          .to_return(status: 200, body: '{"status": "ok"}')

        subject.deliver
        expect(stub).to have_been_requested
      end
    end

    context "on the legacy webhook contract (no contract_version)" do
      it "sends exactly the bare CbvFlowToJson report, with no event_type" do
        captured = nil
        stub_request(:post, webhook_url)
          .with { |req| captured = req; true }
          .to_return(status: 200, body: '{"status": "ok"}')

        subject.deliver
        expected_body = CbvFlowToJson.new(cbv_flow, mock_client_agency, aggregator_report).to_h.to_json
        expect(captured.body).to eq(expected_body)
        expect(JSON.parse(captured.body)).not_to have_key("event_type")
      end

      it "treats contract_version 1 the same as no contract_version" do
        transmission_method_configuration["contract_version"] = "1"
        stub = stub_request(:post, webhook_url)
          .with(headers: { "X-VMI-API-Key" => api_key })
          .with { |req| !JSON.parse(req.body).key?("event_type") }
          .to_return(status: 200, body: '{"status": "ok"}')

        subject.deliver
        expect(stub).to have_been_requested
      end
    end

    context "on webhook contract_version 2" do
      let(:transmission_method_configuration) do
        {
          "webhook_url" => webhook_url,
          "api_key" => api_key,
          "contract_version" => "2"
        }
      end
      let(:captured) { {} }

      before do
        stub_request(:post, webhook_url)
          .with { |req| captured[:request] = req; true }
          .to_return(status: 200, body: '{"status": "ok"}')
      end

      it "sends event_type ReportSubmission as the first key, followed by the report" do
        subject.deliver
        body = JSON.parse(captured[:request].body)
        expect(body.keys.first).to eq("event_type")
        expect(body["event_type"]).to eq("ReportSubmission")
        expect(body.except("event_type").keys).to eq(%w[report_metadata client_information employment_records paystub_images_included])
      end

      it "does not send the API key in any header" do
        subject.deliver
        headers = captured[:request].headers
        expect(headers.keys.map(&:downcase)).not_to include("x-vmi-api-key")
        expect(headers.values).not_to include(api_key)
        expect(headers["X-Vmi-Confirmation-Code"]).to eq("WEBHOOK123")
      end

      it "sends an X-VMI-Signature the receiver can verify with the shared API key" do
        subject.deliver
        request = captured[:request]
        expect(JsonApiSignature.verify(
          request.body,
          request.headers["X-Vmi-Timestamp"],
          request.headers["X-Vmi-Signature"],
          api_key
        )).to be(true)
      end
    end

    context "when agency responds with 500" do
      before do
        stub_request(:post, webhook_url).to_return(status: 500, body: "Internal Server Error")
      end

      it "raises an error" do
        expect { subject.deliver }.to raise_error(/Unexpected response from agency: 500/)
        expect(Rails.logger).to have_received(:error).with(/Unexpected response: 500/)
      end
    end

    %w[400 413 422].each do |status|
      context "when agency responds with #{status}" do
        before do
          stub_request(:post, webhook_url).to_return(status: status.to_i, body: "rejected")
        end

        it "raises a non-retryable error" do
          expect { subject.deliver }.to raise_error(described_class::NonRetryableResponseError, /Unexpected response from agency: #{status}/)
        end
      end
    end

    %w[401 429 503].each do |status|
      context "when agency responds with #{status}" do
        before do
          stub_request(:post, webhook_url).to_return(status: status.to_i, body: "try again")
        end

        it "raises a retryable error" do
          expect { subject.deliver }.to raise_error(/Unexpected response from agency: #{status}/) { |error|
            expect(error).not_to be_a(ApplicationJob::NonRetryableError)
          }
        end
      end
    end

    context "when agency responds with 418" do
      before do
        stub_request(:post, webhook_url).to_return(status: 418, body: "I'm a teapot")
      end

      it "raises an error" do
        expect { subject.deliver }.to raise_error(/Unexpected response from agency: 418/)
        expect(Rails.logger).to have_received(:error).with(/Unexpected response: 418/)
      end
    end

    context "signature generation" do
      it "generates signature via JsonApiSignature with the request body" do
        expect(JsonApiSignature).to receive(:generate).with(
          a_string_including("WEBHOOK123"),
          anything,
          api_key
        ).and_return("mock-signature")

        stub_request(:post, webhook_url).to_return(status: 200, body: '{"status": "ok"}')
        subject.deliver
      end
    end

    context "include_paystubs payload" do
      context "when disabled" do
        before { allow(mock_client_agency).to receive(:include_paystubs).and_return(false) }

        it "omits the attachments block" do
          captured = nil
          stub_request(:post, webhook_url)
            .with { |req| captured = JSON.parse(req.body); true }
            .to_return(status: 200, body: '{"status": "ok"}')

          subject.deliver
          expect(captured).not_to have_key("attachments")
          expect(captured).not_to have_key("paystub_pdf")
        end
      end

      context "when enabled" do
        before { allow(mock_client_agency).to receive(:include_paystubs).and_return(true) }

        it "exposes filenames only — no PDF bytes are sent over the webhook" do
          captured = nil
          stub_request(:post, webhook_url)
            .with { |req| captured = JSON.parse(req.body); true }
            .to_return(status: 200, body: '{"status": "ok"}')

          subject.deliver
          expect(captured["attachments"]).to be_a(Hash)
          expect(captured["attachments"]["report_filename"]).to match(/\AVMI_\w+_\d{8}_ConfWEBHOOK123\.pdf\z/)
          expect(captured["attachments"]["paystubs_filename"]).to match(/\AVMI_\w+_\d{8}_ConfWEBHOOK123_paystubs\.pdf\z/)
          expect(captured).not_to have_key("paystub_pdf")
          expect(captured).not_to have_key("report_pdf")
        end
      end
    end
  end
end
