require "rails_helper"

RSpec.describe Transmitters::WebhookTransmitter, :integration do
  subject { described_class.new(cbv_flow, mock_client_agency, aggregator_report, transmission_method_configuration) }

  let(:completed_at) { Time.find_zone("UTC").local(2025, 5, 1, 1) }
  let(:cbv_applicant) { create(:cbv_applicant, case_number: "ABC1234") }
  let(:confirmation_code) { "WEBHOOK_BASE" }
  let(:cbv_flow) do
    create(:cbv_flow,
      :invited,
      :with_pinwheel_account,
      cbv_applicant: cbv_applicant,
      consented_to_authorized_use_at: completed_at,
      confirmation_code: confirmation_code
    )
  end

  let(:webhook_url) { ENV.fetch("WEBHOOK_TEST_URL", "http://localhost:9292/api/v1/income-report") }
  let(:api_key) { ENV.fetch("WEBHOOK_TEST_API_KEY", "my-secure-guid") }

  # The client_information custom attributes (name => value) to include in the
  # payload. Configurable via WEBHOOK_TEST_CLIENT_INFORMATION as comma-separated
  # key=value pairs, e.g.
  #   WEBHOOK_TEST_CLIENT_INFORMATION="case_number=ABC1234,first_name=John"
  let(:custom_attributes) do
    ENV.fetch("WEBHOOK_TEST_CLIENT_INFORMATION", "case_number=ABC1234")
       .split(",")
       .map { |pair| pair.split("=", 2).map(&:strip) }
       .to_h
  end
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
  let(:aggregator_report) do
    Aggregators::AggregatorReports::CompositeReport.new(
      [ pinwheel_report ],
      days_to_fetch_for_w2: 90,
      days_to_fetch_for_gig: 90
    )
  end

  let(:configured_methods) do
    [
      ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "s3", configuration: { "public_key" => "KEY" }),
      ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "webhook", configuration: {})
    ]
  end

  before do
    allow(mock_client_agency).to receive_messages(id: "sandbox", timezone: "America/New_York", transmission_methods: configured_methods, include_paystubs: false)
    allow(CbvApplicant).to receive(:valid_attributes_for_agency).with("sandbox").and_return(custom_attributes.keys.map(&:to_sym))
    # Return the configured name => value pairs verbatim (string keys, matching
    # the real build_custom_attributes), bypassing the cbv_applicant factory.
    allow(CbvApplicant).to receive(:build_custom_attributes).with("sandbox").and_return(custom_attributes)

    # This is a live integration test (no cassettes). VCR is hooked into
    # WebMock globally and blocks un-cassetted requests to non-ignored hosts
    # (localhost is ignored, which is why the default reference server works
    # but a real host does not), so turn VCR off and allow real connections.
    VCR.turn_off!(ignore_cassettes: true)
    WebMock.allow_net_connect!

    # DIAGNOSTIC (opt-in via WEBHOOK_TEST_DEBUG): log the server response for
    # every request the suite makes, regardless of whether the example calls
    # #deliver (which raises and only logs the body) or posts directly. Lets us
    # see the response code/body for each scenario in one run. Off in CI.
    if ENV["WEBHOOK_TEST_DEBUG"].present?
      allow_any_instance_of(Net::HTTP).to receive(:request).and_wrap_original do |original, *args, &block|
        original.call(*args, &block).tap do |res|
        end
      end
    end
  end

  after do
    WebMock.disable_net_connect!
    VCR.turn_on!
  end


  describe "#deliver" do
    let(:confirmation_code) { "WEBHOOK_DELIVER" }

    it "successfully delivers to a running reference server" do
      result = subject.deliver
      expect(result).to eq("ok")
    end

    # Diagnostic (opt-in via WEBHOOK_TEST_DEBUG): posts the happy-path payload
    # and prints exactly what we sent and what the server returned. Useful when
    # the sunny-day delivery fails (e.g. a 400) and you need to see the server's
    # validation message. Skipped in CI.
    it "DIAGNOSTIC: prints the request payload and server response", if: ENV["WEBHOOK_TEST_DEBUG"].present? do
      uri = URI(webhook_url)
      body = CbvFlowToJson.new(cbv_flow, mock_client_agency, aggregator_report).to_h.to_json

      req = Net::HTTP::Post.new(uri)
      req.content_type = "application/json"
      req.body = body
      timestamp = Time.now.to_i.to_s
      req["X-VMI-Timestamp"] = timestamp
      req["X-VMI-Signature"] = JsonApiSignature.generate(body, timestamp, api_key)
      req["X-VMI-API-Key"] = api_key
      req["X-VMI-Confirmation-Code"] = cbv_flow.confirmation_code

      res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: uri.scheme == "https") { |http| http.request(req) }
    end

    it "sends a valid JSON payload with expected top-level keys" do
      sent_body = nil
      allow(Net::HTTP).to receive(:start).and_wrap_original do |original, *args, **kwargs, &block|
        original.call(*args, **kwargs) do |http|
          allow(http).to receive(:request).and_wrap_original do |orig_request, req|
            sent_body = req.body
            orig_request.call(req)
          end
          block.call(http)
        end
      end

      subject.deliver

      payload = JSON.parse(sent_body)
      expect(payload).to have_key("report_metadata")
      expect(payload).to have_key("client_information")
      expect(payload).to have_key("employment_records")
    end
  end

  describe "pay_frequency nullable" do
    let(:confirmation_code) { "WEBHOOK_PAYFREQ_NULL" }
    let(:aggregator_report) do
      Aggregators::AggregatorReports::CompositeReport.new(
        [ argyle_report ],
        days_to_fetch_for_w2: 90,
        days_to_fetch_for_gig: 90
      )
    end
    let(:argyle_report) { build(:argyle_report, :with_argyle_account) }

    before do
      # Override the Argyle income to have nil pay_frequency (as real Argyle API returns for gig workers)
      allow(argyle_report).to receive(:incomes).and_return([
        Aggregators::ResponseObjects::Income.new(
          account_id: "argyle_report1",
          pay_frequency: nil,
          compensation_amount: 500.00,
          compensation_unit: "hourly"
        )
      ])
    end


    it "accepts a payload with pay_frequency null" do
      result = subject.deliver
      expect(result).to eq("ok")
    end
  end

  describe "gross_pay_line_items with nil amounts are filtered out" do
    let(:confirmation_code) { "WEBHOOK_NIL_EARNING" }
    let(:pinwheel_report) { build(:pinwheel_report, :with_pinwheel_account) }

    before do
      allow(pinwheel_report).to receive(:paystubs).and_return([
        Aggregators::ResponseObjects::Paystub.new(
          account_id: "account1",
          gross_pay_amount: 1111,
          net_pay_amount: 1000,
          gross_pay_ytd: 5555,
          pay_period_start: "2021-09-01",
          pay_period_end: "2021-09-15",
          pay_date: "2021-09-20",
          hours: 40,
          earnings: [
            Aggregators::ResponseObjects::Earning.new(name: "Regular", amount: 800),
            Aggregators::ResponseObjects::Earning.new(name: "Bonus", amount: nil)
          ],
          deductions: []
        )
      ])
    end

    it "delivers successfully, excluding nil-amount earnings from the payload" do
      result = subject.deliver
      expect(result).to eq("ok")
    end
  end

  # The shapes a partner rejected in production (a one-line employer address, a
  # deduction with no amount), plus a cancelled gig with no end date and a masked
  # account number with fewer than 4 digits. cbv_flow_to_json_to_h_contract_spec.rb
  # covers the rest without needing the reference server.
  describe "payload edge cases from real Argyle data" do
    let(:confirmation_code) { "WEBHOOK_EDGE_CASES" }
    let(:argyle_report) { build(:argyle_report, :with_argyle_account) }
    let(:aggregator_report) do
      Aggregators::AggregatorReports::CompositeReport.new(
        [ pinwheel_report, argyle_report ],
        days_to_fetch_for_w2: 90,
        days_to_fetch_for_gig: 90
      )
    end

    before do
      allow(mock_client_agency).to receive(:include_direct_deposit_last_4).and_return(true)

      employment = argyle_report.employments.first
      employment.employer_address = "202 Westlake Ave N, Seattle, WA 98109"
      employment.employer_address_parts = { "line1" => "202 Westlake Ave N", "line2" => nil, "city" => "Seattle", "state" => "WA", "postal_code" => "98109", "country" => "US" }

      paystub = argyle_report.paystubs.first
      paystub.deductions = [
        OpenStruct.new(category: "Medical", tax: "pre_tax", amount: 5000),
        OpenStruct.new(category: "Memo line", tax: "unknown", amount: nil)
      ]
      paystub.direct_deposit_accounts = [ "623", "1111" ]

      pinwheel_report.gigs << Aggregators::ResponseObjects::Gig.new(
        account_id: "account1", start_date: "2020-12-10", end_date: nil, compensation_amount: 1000
      )
    end

    it "delivers a payload the reference server accepts" do
      result = subject.deliver
      expect(result).to eq("ok")
    end
  end

  describe "server rejects invalid pay_frequency" do
    let(:confirmation_code) { "WEBHOOK_BAD_PAYFREQ" }

    it "returns an error for an invalid pay_frequency value" do
      uri = URI(webhook_url)
      payload = CbvFlowToJson.new(cbv_flow, mock_client_agency, aggregator_report).to_h
      payload[:employment_records][0][:pay_frequency] = "INVALID_FREQUENCY"
      body = payload.to_json

      req = Net::HTTP::Post.new(uri)
      req.content_type = "application/json"
      req.body = body
      timestamp = Time.now.to_i.to_s
      req["X-VMI-Timestamp"] = timestamp
      req["X-VMI-Signature"] = JsonApiSignature.generate(body, timestamp, api_key)
      req["X-VMI-API-Key"] = api_key
      req["X-VMI-Confirmation-Code"] = cbv_flow.confirmation_code

      res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: uri.scheme == "https") { |http| http.request(req) }

      expect(res.code).to eq("400")
      error_body = JSON.parse(res.body)
      expect(error_body["error_code"]).to eq("VALIDATION_ERROR")
    end
  end

  describe "server rejects a request signed with the wrong API key" do
    let(:confirmation_code) { "WEBHOOK_BAD_APIKEY" }

    it "returns 401" do
      uri = URI(webhook_url)
      payload = CbvFlowToJson.new(cbv_flow, mock_client_agency, aggregator_report).to_h
      body = payload.to_json
      wrong_key = "wrong-api-key-value"

      req = Net::HTTP::Post.new(uri)
      req.content_type = "application/json"
      req.body = body
      timestamp = Time.now.to_i.to_s
      req["X-VMI-Timestamp"] = timestamp
      req["X-VMI-Signature"] = JsonApiSignature.generate(body, timestamp, wrong_key)
      req["X-VMI-API-Key"] = wrong_key
      req["X-VMI-Confirmation-Code"] = cbv_flow.confirmation_code

      res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: uri.scheme == "https") { |http| http.request(req) }

      expect(res.code).to eq("401")
      error_body = JSON.parse(res.body)
      expect(error_body["error_code"]).to eq("AUTHENTICATION_ERROR")
    end
  end

  describe "with bad credentials" do
    let(:confirmation_code) { "WEBHOOK_BAD_CREDS_JOB" }

    it "fails the transmission and records the error" do
      bad_config = transmission_method_configuration.merge("api_key" => "wrong-api-key-value")
      transmission = create(:cbv_flow_transmission,
        cbv_flow: cbv_flow,
        method_type: :webhook,
        status: :pending,
        configuration: bad_config
      )

      allow_any_instance_of(CbvFlowTransmissionJob).to receive(:set_aggregator_report).and_return(aggregator_report)
      allow_any_instance_of(CbvFlowTransmissionJob).to receive(:event_logger)
        .and_return(instance_double(GenericEventTracker, track: nil))

      expect {
        CbvFlowTransmissionJob.new.perform(transmission.id)
      }.to raise_error(/Unexpected response from agency: 401/)

      transmission.reload
      expect(transmission).to be_failed
      expect(transmission.last_error).to be_present
      expect(transmission.succeeded_at).to be_nil
      expect(cbv_flow.reload.transmitted_at).to be_nil
    end
  end

  describe "events contract (contract_version 2)" do
    let(:transmission_method_configuration) do
      { "webhook_url" => webhook_url, "api_key" => api_key, "contract_version" => "2" }
    end
    let(:file_method_configurations) do
      {
        sftp: { "path_prefix" => "upload/inbox" },
        s3: { "path_prefix" => "vmi/reports", "public_key" => "KEY" },
        shared_email: { "email" => "caseworker@example.gov" }
      }
    end
    let(:configured_methods) do
      file_method_configurations.map do |method, configuration|
        ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: method.to_s, configuration: configuration)
      end + [
        ClientAgencyConfig::ClientAgency::TransmissionMethodEntry.new(method: "webhook", configuration: transmission_method_configuration)
      ]
    end
    let(:cbv_applicant) { create(:cbv_applicant, case_number: "ABC1234", partner_identifier: "12345") }

    # Every request the examples send, in order, as sent on the wire.
    let(:sent_requests) { [] }

    before do
      allow_any_instance_of(TransmissionCompleteWebhookJob).to receive(:agency_config)
        .and_return({ cbv_flow.client_agency_id => mock_client_agency })

      allow(Net::HTTP).to receive(:start).and_wrap_original do |original, *args, **kwargs, &block|
        original.call(*args, **kwargs) do |http|
          allow(http).to receive(:request).and_wrap_original do |orig_request, req|
            sent_requests << req
            orig_request.call(req)
          end
          block.call(http)
        end
      end
    end

    describe "ReportSubmission" do
      let(:confirmation_code) { "WEBHOOK_V2_REPORT" }

      it "is delivered with an event_type and without the API key" do
        expect(subject.deliver).to eq("ok")

        request = sent_requests.last
        expect(JSON.parse(request.body)["event_type"]).to eq("ReportSubmission")
        expect(request["X-VMI-API-Key"]).to be_nil
      end
    end

    describe "TransmissionComplete" do
      let(:confirmation_code) { "WEBHOOK_V2_COMPLETE" }

      it "is delivered for each non-webhook method, with a uri matching the ReportSubmission's filenames" do
        transmissions = file_method_configurations.map do |method, configuration|
          create(:cbv_flow_transmission, cbv_flow: cbv_flow, method_type: method,
            status: :succeeded, succeeded_at: Time.current, configuration: configuration)
        end

        expect(subject.deliver).to eq("ok")
        filenames = JSON.parse(sent_requests.last.body).dig("report_metadata", "filenames")
        expect(filenames.keys).to contain_exactly("sftp", "s3")

        transmissions.each do |transmission|
          expect(TransmissionCompleteWebhookJob.new.perform(transmission.id)).to eq("ok")

          request = sent_requests.last
          event = JSON.parse(request.body)
          expect(event).to include(
            "event_type" => "TransmissionComplete",
            "confirmation_code" => confirmation_code,
            "transmission_method" => transmission.method_type
          )
          # nil for shared_email, which produces no file and has no filenames entry
          expect(event["uri"]).to eq(filenames[transmission.method_type])
          expect(request["X-VMI-API-Key"]).to be_nil
        end
      end
    end

    describe "a TransmissionComplete the server rejects as invalid" do
      let(:confirmation_code) { "WEBHOOK_V2_INVALID" }

      it "raises a non-retryable error, so the job isn't retried" do
        expect {
          described_class.post_event(transmission_method_configuration,
            event_type: described_class::TRANSMISSION_COMPLETE,
            confirmation_code: confirmation_code,
            payload: { confirmation_code: confirmation_code, transmission_method: "sftp", completed_at: Time.current.utc.iso8601 })
        }.to raise_error(described_class::NonRetryableResponseError, /Unexpected response from agency: 400/)
      end
    end
  end
end
