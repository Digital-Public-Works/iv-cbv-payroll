require "rails_helper"

RSpec.describe Aggregators::PaystubsPdfService do
  let(:cbv_flow) { create(:cbv_flow, :invited) }
  let(:argyle_service) { instance_double(Aggregators::Sdk::ArgyleService) }
  let(:pinwheel_service) { instance_double(Aggregators::Sdk::PinwheelService) }

  subject do
    described_class.new(
      cbv_flow: cbv_flow,
      argyle_service: argyle_service,
      pinwheel_service: pinwheel_service
    )
  end

  let(:sample_pdf_bytes) { "%PDF-1.4 test content" }
  let(:argyle_account_id) { "argyle-123" }
  let(:pinwheel_account_id) { "pinwheel-456" }

  before do
    create(:payroll_account, :argyle_fully_synced, cbv_flow: cbv_flow, aggregator_account_id: argyle_account_id)
    create(:payroll_account, :pinwheel_fully_synced, cbv_flow: cbv_flow, aggregator_account_id: pinwheel_account_id)
  end

  describe "#collect_document_refs" do
    it "collects documents from both Argyle and Pinwheel services" do
      from_date = 90.days.ago.to_date
      to_date = cbv_flow.created_at.to_date

      allow(argyle_service).to receive(:fetch_payroll_documents_api).with(
        account: argyle_account_id,
        from_available_date: from_date,
        to_available_date: to_date
      ).and_return({
        "results" => [
          { "id" => "arg-doc-1", "document_type" => "payout-statement", "file_url" => "http://argyle/1", "available_date" => "2023-01-01" }
        ]
      })

      allow(pinwheel_service).to receive(:fetch_paystubs_api).with(
        account_id: pinwheel_account_id,
        from_pay_date: from_date,
        to_pay_date: to_date
      ).and_return({
        "data" => [
          {
            "id" => "pin-ps-1",
            "pay_date" => "2023-01-02",
            "document" => { "id" => "pin-doc-1", "download_url" => "http://pinwheel/1" }
          }
        ]
      })

      refs = subject.send(:collect_document_refs)

      expect(refs.size).to eq(2)
      expect(refs).to include(hash_including(provider: :argyle, document_id: "arg-doc-1"))
      expect(refs).to include(hash_including(provider: :pinwheel, document_id: "pin-doc-1"))
    end

    it "handles missing services gracefully" do
      service = described_class.new(cbv_flow: cbv_flow, argyle_service: argyle_service)
      allow(argyle_service).to receive(:fetch_payroll_documents_api).and_return({ "results" => [] })
      
      expect { service.send(:collect_document_refs) }.not_to raise_error
    end
  end

  describe "#fetch_single" do
    it "uses PinwheelService for Pinwheel documents" do
      ref = { provider: :pinwheel, file_url: "http://pinwheel/1" }
      expect(pinwheel_service).to receive(:fetch_payroll_document_file).with(file_url: "http://pinwheel/1").and_return([sample_pdf_bytes, "application/pdf"])
      
      result = subject.send(:fetch_single, ref)
      expect(result[:bytes]).to eq(sample_pdf_bytes)
    end

    it "uses ArgyleService for Argyle documents" do
      ref = { provider: :argyle, file_url: "http://argyle/1" }
      expect(argyle_service).to receive(:fetch_payroll_document_file).with(file_url: "http://argyle/1").and_return([sample_pdf_bytes, "application/pdf"])
      
      result = subject.send(:fetch_single, ref)
      expect(result[:bytes]).to eq(sample_pdf_bytes)
    end
  end
end
