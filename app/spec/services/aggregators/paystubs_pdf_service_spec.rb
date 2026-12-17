require "rails_helper"

RSpec.describe Aggregators::PaystubsPdfService do
  subject do
    described_class.new(cbv_flow: cbv_flow, argyle_service: argyle_service)
  end

  let(:cbv_flow)       { create(:cbv_flow, :invited) }
  let(:argyle_service) { instance_double(Aggregators::Sdk::ArgyleService) }

  let(:sample_pdf_bytes) do
    File.binread(
      Rails.root.join("spec", "support", "fixtures", "argyle", "shared", "mock_paystub.pdf")
    )
  end

  # Create a payroll account with a known ID and attach it to the flow.
  let(:account_id) { "test-acct-1" }

  before do
    create(:payroll_account, :argyle_fully_synced, cbv_flow: cbv_flow, aggregator_account_id: account_id)
  end

  # Returns a payroll-document hash as the list endpoint would.
  def doc(id, available_date:, file_url: "https://example.test/#{id}", document_type: "payout-statement")
    { "id" => id, "document_type" => document_type, "file_url" => file_url, "available_date" => available_date }
  end

  # The service now bounds the request by availability date, so match on the
  # account and allow whatever window it passes.
  def stub_docs(account:, docs:)
    allow(argyle_service).to receive(:fetch_payroll_documents_api)
      .with(hash_including(account: account))
      .and_return({ "results" => docs })
  end

  def stub_file(url, bytes: sample_pdf_bytes, content_type: "application/pdf")
    allow(argyle_service).to receive(:fetch_payroll_document_file)
      .with(file_url: url)
      .and_return([ bytes, content_type ])
  end


  describe "Pinwheel accounts" do
    # Payroll documents come from Argyle; a Pinwheel account ID means nothing to Argyle's API.
    it "only asks Argyle for documents on Argyle accounts" do
      create(:payroll_account, :pinwheel_fully_synced, cbv_flow: cbv_flow, aggregator_account_id: "pinwheel-acct-1")
      allow(argyle_service).to receive(:fetch_payroll_documents_api).and_return({ "results" => [] })

      subject.generate rescue nil

      expect(argyle_service).to have_received(:fetch_payroll_documents_api).with(hash_including(account: account_id)).once
      expect(argyle_service).not_to have_received(:fetch_payroll_documents_api).with(hash_including(account: "pinwheel-acct-1"))
    end
  end

  describe "document window and alignment" do
    # Without a window Argyle returns every document it holds for the account,
    # which is how a 90-day report ended up with 150+ statements going back years.
    it "bounds the request by the agency's pay_income_days when there is no report" do
      allow(argyle_service).to receive(:fetch_payroll_documents_api).and_return({ "results" => [] })

      subject.generate rescue nil

      days = ClientAgencyConfig.instance[cbv_flow.client_agency_id].pay_income_days.values.compact.max
      expect(argyle_service).to have_received(:fetch_payroll_documents_api).with(
        account: account_id,
        from_available_date: days.days.ago.to_date,
        to_available_date: cbv_flow.created_at.to_date
      )
    end

    context "when a report is present" do
      let(:report) do
        instance_double(Aggregators::AggregatorReports::CompositeReport,
          summarize_by_employer: {},
          employer_names_by_image_presence: { with: [], without: [] },
          from_date: Date.new(2026, 6, 2),
          to_date: Date.new(2026, 8, 31)
        ).tap { |r| allow(r).to receive(:present?).and_return(true) }
      end
      let(:service_with_report) do
        described_class.new(cbv_flow: cbv_flow, argyle_service: argyle_service,
          current_agency: nil, aggregator_report: report)
      end

      it "uses the report's own window" do
        allow(argyle_service).to receive(:fetch_payroll_documents_api).and_return({ "results" => [] })

        service_with_report.generate rescue nil

        expect(argyle_service).to have_received(:fetch_payroll_documents_api).with(
          account: account_id,
          from_available_date: Date.new(2026, 6, 2),
          to_available_date: Date.new(2026, 8, 31)
        )
      end
    end
  end

  describe "#generate" do
    context "happy path: account has valid payout-statement docs" do
      before do
        stub_docs(account: account_id, docs: [
          doc("doc-c", available_date: "2024-03-01T00:00:00Z"),
          doc("doc-a", available_date: "2024-01-01T00:00:00Z"),
          doc("doc-b", available_date: "2024-02-01T00:00:00Z")
        ])
        %w[doc-a doc-b doc-c].each { |id| stub_file("https://example.test/#{id}") }
      end

      it "returns a Result with combined PDF content" do
        result = subject.generate
        expect(result).to be_a(described_class::Result)
        expect(result.content).to start_with("%PDF")
        expect(result.file_size).to eq(result.content.bytesize)
      end

      it "fetches files in available_date ascending order" do
        order = []
        allow(argyle_service).to receive(:fetch_payroll_document_file) do |file_url:|
          order << file_url.split("/").last
          [ sample_pdf_bytes, "application/pdf" ]
        end

        subject.generate
        expect(order).to eq(%w[doc-a doc-b doc-c])
      end

      it "reports a page_count > 0" do
        expect(subject.generate.page_count).to be > 0
      end
    end

    context "with docs from multiple accounts in mixed order" do
      let(:account_id_b) { "test-acct-2" }

      before do
        create(:payroll_account, :argyle_fully_synced, cbv_flow: cbv_flow, aggregator_account_id: account_id_b)

        stub_docs(account: account_id, docs: [
          doc("doc-a3", available_date: "2024-03-01T00:00:00Z"),
          doc("doc-a1", available_date: "2024-01-01T00:00:00Z")
        ])
        stub_docs(account: account_id_b, docs: [
          doc("doc-b2", available_date: "2024-02-01T00:00:00Z"),
          doc("doc-b1", available_date: "2024-01-01T00:00:00Z")
        ])
        %w[doc-a1 doc-a3 doc-b1 doc-b2].each { |id| stub_file("https://example.test/#{id}") }
      end

      it "groups by account (most-recent-doc account first), ascending within group" do
        captured_refs = nil
        allow(subject).to receive(:fetch_documents_parallel) do |refs|
          captured_refs = refs
          refs.map { { bytes: sample_pdf_bytes, content_type: "application/pdf" } }
        end

        subject.generate
        expect(captured_refs.map { |r| r[:document_id] }).to eq(%w[doc-a1 doc-a3 doc-b1 doc-b2])
      end
    end

    context "when no accounts have any payout-statement docs" do
      before do
        stub_docs(account: account_id, docs: [])
      end

      it "raises NoPaystubsError" do
        expect { subject.generate }.to raise_error(described_class::NoPaystubsError)
      end
    end

    context "when docs have wrong document_type or blank file_url" do
      before do
        stub_docs(account: account_id, docs: [
          doc("doc-w2",   available_date: "2024-01-01T00:00:00Z", document_type: "W-2"),
          doc("doc-nurl", available_date: "2024-01-01T00:00:00Z", file_url: ""),
          doc("doc-ok",   available_date: "2024-02-01T00:00:00Z")
        ])
        stub_file("https://example.test/doc-ok")
      end

      it "skips them and still succeeds with the valid doc" do
        result = subject.generate
        expect(result).to be_a(described_class::Result)
        expect(argyle_service).not_to have_received(:fetch_payroll_document_file)
          .with(file_url: "https://example.test/doc-w2")
      end
    end

    context "when every doc is filtered out (all wrong type)" do
      before do
        stub_docs(account: account_id, docs: [
          doc("doc-1", available_date: "2024-01-01T00:00:00Z", document_type: "W-2")
        ])
      end

      it "raises NoPaystubsError" do
        expect { subject.generate }.to raise_error(described_class::NoPaystubsError)
      end
    end

    context "when a file fetch fails" do
      before do
        stub_docs(account: account_id, docs: [
          doc("doc-a", available_date: "2024-01-01T00:00:00Z"),
          doc("doc-b", available_date: "2024-02-01T00:00:00Z")
        ])
        stub_file("https://example.test/doc-a")
        allow(argyle_service).to receive(:fetch_payroll_document_file)
          .with(file_url: "https://example.test/doc-b")
          .and_raise(Faraday::ServerError.new("boom"))
      end

      it "raises so the job retries the whole bundle" do
        expect { subject.generate }.to raise_error(Faraday::ServerError)
      end
    end

    context "with an image content type" do
      let(:image_bytes) { "\x89PNG\r\n\x1a\n".b + ("\x00" * 16) }

      before do
        stub_docs(account: account_id, docs: [
          doc("doc-img", available_date: "2024-01-01T00:00:00Z"),
          doc("doc-pdf", available_date: "2024-02-01T00:00:00Z")
        ])
        stub_file("https://example.test/doc-img", bytes: image_bytes, content_type: "image/png")
        stub_file("https://example.test/doc-pdf")

        wicked = instance_double(WickedPdf)
        allow(WickedPdf).to receive(:new).and_return(wicked)
        allow(wicked).to receive(:pdf_from_string).and_return(sample_pdf_bytes)
      end

      it "wraps the image into a PDF via wicked_pdf" do
        result = subject.generate
        expect(result.content).to start_with("%PDF")
        expect(WickedPdf).to have_received(:new).at_least(:once)
      end
    end

    context "with an unsupported content type" do
      before do
        stub_docs(account: account_id, docs: [
          doc("doc-zip", available_date: "2024-01-01T00:00:00Z"),
          doc("doc-pdf", available_date: "2024-02-01T00:00:00Z")
        ])
        stub_file("https://example.test/doc-zip", content_type: "application/zip", bytes: "PK\x03\x04")
        stub_file("https://example.test/doc-pdf")
      end

      it "skips the unsupported doc and continues" do
        allow(Rails.logger).to receive(:warn)
        result = subject.generate
        expect(result).to be_a(described_class::Result)
        expect(Rails.logger).to have_received(:warn).with(/unsupported content-type=application\/zip/)
      end
    end
  end

  # Coverage for the caseworker cover page (the transmitter path passes
  # current_agency + aggregator_report; the client-download path does not).
  # These let ApplicationController.renderer.render run for real against the
  # actual template + layout — the step the recent change touched — but stub
  # the HTML->PDF conversion so the suite doesn't depend on the wkhtmltopdf
  # binary. A missing helper or a broken layout helper would surface here as a
  # rescued render failure rather than being swallowed silently in production.
  describe "#generate with a caseworker cover page" do
    # The cover template formats consented_to_authorized_use_at unguarded, so
    # the flow needs a consent timestamp for the render to succeed.
    let(:cbv_flow) { create(:cbv_flow, :invited, consented_to_authorized_use_at: 10.minutes.ago) }

    let(:current_agency) do
      instance_double(ClientAgencyConfig::ClientAgency,
        id:                 "sandbox",
        logo_path:          "https://example.test/logo.png", # URL logo => no asset-pipeline lookup
        allow_user_comment: allow_user_comment,
        allow_outside_jobs: allow_outside_jobs,
        partner_config_id:  sandbox_partner_config&.id,
        config_version:     sandbox_partner_config&.updated_at
      ).tap { |a| allow(a).to receive(:present?).and_return(true) }
    end

    let(:sandbox_partner_config) { PartnerConfig.find_by(partner_id: "sandbox") }

    let(:allow_user_comment) { true }
    let(:allow_outside_jobs) { true }
    let(:employers_with_images)    { %w[Aramark Target] }
    let(:employers_without_images) { %w[Walmart] }
    let(:aggregator_report) do
      instance_double(Aggregators::AggregatorReports::CompositeReport,
        summarize_by_employer:            {},
        employer_names_by_image_presence: { with: employers_with_images, without: employers_without_images },
        from_date:                        Date.new(2024, 1, 1),
        to_date:                          Date.new(2024, 1, 31)
      ).tap { |r| allow(r).to receive(:present?).and_return(true) }
    end

    let(:service_with_cover) do
      described_class.new(
        cbv_flow:          cbv_flow,
        argyle_service:    argyle_service,
        current_agency:    current_agency,
        aggregator_report: aggregator_report
      )
    end

    def no_cover_page_count
      described_class.new(cbv_flow: cbv_flow, argyle_service: argyle_service).generate.page_count
    end

    before do
      # One real paystub PDF so the merged body has content.
      stub_docs(account: account_id, docs: [ doc("doc-a", available_date: "2024-01-01T00:00:00Z") ])
      stub_file("https://example.test/doc-a")

      # Real HTML render; stub only the HTML->PDF step and capture the HTML.
      wicked = instance_double(WickedPdf)
      allow(WickedPdf).to receive(:new).and_return(wicked)
      allow(wicked).to receive(:pdf_from_string) { |html| @cover_html = html; sample_pdf_bytes }
    end

    it "renders the cover via ApplicationController.renderer and prepends it to the bundle" do
      allow(ApplicationController).to receive(:renderer).and_call_original
      baseline = no_cover_page_count

      result = service_with_cover.generate

      expect(result).to be_a(described_class::Result)
      expect(result.content).to start_with("%PDF")
      expect(result.page_count).to be > baseline                # cover added page(s)
      expect(ApplicationController).to have_received(:renderer)  # used the new render path
      expect(@cover_html).to include("cbv-header__pilot-name")   # the real template rendered
      # Helpers that resolve the agency themselves (rather than via locals) need
      # the renderer's assigns; without them the alt text degrades to " Logo".
      expect(@cover_html).to include('alt="CBV Logo"')
    end

    it "does not silently drop the cover on a successful render" do
      allow(Rails.logger).to receive(:warn)
      service_with_cover.generate
      expect(Rails.logger).not_to have_received(:warn).with(/caseworker cover generation failed/)
    end

    context "when the agency has no logo configured" do
      let(:current_agency) do
        instance_double(ClientAgencyConfig::ClientAgency, id: "sandbox", logo_path: "", allow_user_comment: true, allow_outside_jobs: true,
                        partner_config_id: sandbox_partner_config&.id, config_version: sandbox_partner_config&.updated_at)
          .tap { |a| allow(a).to receive(:present?).and_return(true) }
      end

      it "still renders the cover via the textual agency-header fallback" do
        allow(Rails.logger).to receive(:warn)
        result = service_with_cover.generate

        expect(result).to be_a(described_class::Result)
        expect(@cover_html).to include("cbv-header__pilot-name")
        expect(@cover_html).to include("CBV Test Agency") # the fallback resolved an agency name
        expect(Rails.logger).not_to have_received(:warn).with(/caseworker cover generation failed/)
      end
    end

    context "when cover rendering raises" do
      before do
        allow(ApplicationController).to receive(:renderer).and_raise(StandardError.new("render boom"))
      end

      it "propagates the error instead of swallowing it" do
        expect { service_with_cover.generate }.to raise_error(StandardError, "render boom")
      end
    end

    it "does not attempt a cover render when current_agency/aggregator_report are absent" do
      allow(ApplicationController).to receive(:renderer).and_call_original

      described_class.new(cbv_flow: cbv_flow, argyle_service: argyle_service).generate

      expect(ApplicationController).not_to have_received(:renderer)
    end

    it "lists both the jobs with and the jobs without pay stub images on the cover" do
      service_with_cover.generate

      expect(@cover_html).to include("Aramark", "Target", "Walmart")
      expect(@cover_html).to include("Pay stubs are available for the jobs listed below")
      expect(@cover_html).to include(I18n.t("transmitters.paystubs_caseworker_cover.employers_without_images_intro"))
      expect(@cover_html).to include(I18n.t("transmitters.paystubs_caseworker_cover.images_availability_note"))
      expect(@cover_html).to include("Review the report for more complete information")
    end

    # Graceful degradation: a configured partner whose flow has no pay stub
    it "mentions client comments and asks about other jobs by default" do
      service_with_cover.generate

      expect(@cover_html).to include(I18n.t("transmitters.paystubs_caseworker_cover.supplement_body"))
      expect(@cover_html).to include(I18n.t("transmitters.paystubs_caseworker_cover.client_information"))
      expect(@cover_html).to include(I18n.t("transmitters.paystubs_caseworker_cover.additional_jobs"))
    end

    context "when the partner does not allow user comments" do
      let(:allow_user_comment) { false }

      it "does not mention client comments" do
        service_with_cover.generate

        expect(@cover_html).to include(I18n.t("transmitters.paystubs_caseworker_cover.supplement_body_no_comments"))
        expect(@cover_html).not_to include(I18n.t("transmitters.paystubs_caseworker_cover.supplement_body"))
      end
    end

    context "when the partner does not ask about outside jobs" do
      let(:allow_outside_jobs) { false }

      it "leaves out the other-jobs row and the then-empty client information table" do
        service_with_cover.generate

        expect(@cover_html).not_to include(I18n.t("transmitters.paystubs_caseworker_cover.additional_jobs"))
        expect(@cover_html).not_to include(I18n.t("transmitters.paystubs_caseworker_cover.client_information"))
        expect(@cover_html).to include(I18n.t("transmitters.paystubs_caseworker_cover.report_details"))
      end
    end

    # images still gets a (cover-only) file so the absence is explicit.
    context "when there are no pay stub images (caseworker mode)" do
      let(:employers_with_images)    { [] }
      let(:employers_without_images) { %w[Aramark Target Walmart] }

      before do
        stub_docs(account: account_id, docs: []) # override outer stub: no documents
      end

      it "returns a cover-only Result instead of raising NoPaystubsError" do
        result = nil
        expect { result = service_with_cover.generate }.not_to raise_error
        expect(result).to be_a(described_class::Result)
        expect(result.content).to start_with("%PDF")
        expect(result.page_count).to be > 0
      end

      it "renders only the 'did not find' list (no available-jobs section)" do
        service_with_cover.generate

        expect(@cover_html).to include(I18n.t("transmitters.paystubs_caseworker_cover.employers_without_images_intro"))
        expect(@cover_html).not_to include("Pay stubs are available for the jobs listed below")
      end
    end
  end
end
