# frozen_string_literal: true

require "combine_pdf"

# Builds a single combined PDF of payout-statement documents for all accounts
# on the CBV flow (Argyle only). Documents are fetched via the payroll-documents
# list endpoint filtered by account ID, then merged in available_date order
# with accounts grouped most-recent-first.
module Aggregators
  class PaystubsPdfService
    MAX_PARALLEL = 3
    SUPPORTED_DOCUMENT_TYPE = "payout-statement"
    SUPPORTED_IMAGE_PREFIX = "image/"
    SUPPORTED_PDF_PREFIX = "application/pdf"

    Result = Struct.new(:content, :page_count, :file_size, keyword_init: true)

    class NoPaystubsError < StandardError; end

    def initialize(cbv_flow:, argyle_service: nil, pinwheel_service: nil, current_agency: nil, aggregator_report: nil)
      @cbv_flow = cbv_flow
      @argyle_service = argyle_service
      @pinwheel_service = pinwheel_service
      @current_agency = current_agency
      @aggregator_report = aggregator_report
    end

    def generate
      refs = collect_document_refs
      docs = refs.empty? ? [] : fetch_documents_parallel(refs)
      pdf_parts = docs.filter_map { |d| normalize_to_pdf(d) }

      if pdf_parts.empty?
        # No pay stub images are available. In caseworker mode we still return a
        # cover-only file so the absence is communicated explicitly (rather than
        # silently omitting the file). The client path (no caseworker cover here)
        # raises so the report omits the paystubs section entirely.
        raise NoPaystubsError, "no paystub documents found for any account" unless caseworker_mode?

        cover = generate_caseworker_cover
        raise NoPaystubsError, "caseworker cover render produced no content" if cover.blank?

        return Result.new(content: cover, page_count: page_count(cover), file_size: cover.bytesize)
      end

      merged = merge(pdf_parts)

      if caseworker_mode?
        cover = generate_caseworker_cover
        merged = prepend_pdf(cover, merged) if cover
      end

      Result.new(content: merged, page_count: page_count(merged), file_size: merged.bytesize)
    end

    private

    # Caseworker mode prepends the cover page and always produces a file (even
    # with no images). It is selected by the caller passing current_agency and
    # aggregator_report; the client path passes neither.
    def caseworker_mode?
      @current_agency.present? && @aggregator_report.present?
    end

    def accounts_for_service(type)
      @cbv_flow.payroll_accounts.where(type: type.sti_name).pluck(:aggregator_account_id).compact.uniq
    end

    # The report's own window when we have a report, otherwise the widest window
    # the agency configures. Without a report we cannot know whether the account
    # is w2 or gig, so taking the maximum errs towards including a document
    # rather than dropping one that belongs on the report.
    def document_window
      if @aggregator_report.present?
        [ @aggregator_report.from_date, @aggregator_report.to_date ]
      else
        pay_income_days = ClientAgencyConfig.instance[@cbv_flow.client_agency_id]&.pay_income_days || {}
        days = pay_income_days.values.compact.max
        return [ nil, nil ] if days.blank?

        [ days.days.ago.to_date, @cbv_flow.created_at.to_date ]
      end
    end

    def collect_document_refs
      refs = []
      from_date, to_date = document_window

      if @argyle_service.present?
        accounts_for_service(PayrollAccount::Argyle).each do |account_id|
          @argyle_service.fetch_payroll_documents_api(
            account: account_id,
            from_available_date: from_date,
            to_available_date: to_date
          )["results"]
            .select { |d| d["document_type"] == SUPPORTED_DOCUMENT_TYPE && d["file_url"].present? }
            .each do |doc|
              refs << {
                provider: :argyle,
                document_id: doc["id"],
                file_url: doc["file_url"],
                available_date: doc["available_date"],
                account_id: account_id
              }
            end
        end
      end

      if @pinwheel_service.present?
        accounts_for_service(PayrollAccount::Pinwheel).each do |account_id|
          @pinwheel_service.fetch_paystubs_api(
            account_id: account_id,
            from_pay_date: from_date,
            to_pay_date: to_date
          )["data"]
            .select { |ps| ps["document"]&.[]("download_url").present? }
            .each do |ps|
              doc = ps["document"]
              refs << {
                provider: :pinwheel,
                document_id: doc["id"],
                file_url: doc["download_url"],
                available_date: ps["pay_date"],
                account_id: account_id
              }
            end
        end
      end

      sort_refs(refs)
    end

    def sort_refs(refs)
      refs.group_by { |r| r[:account_id] }
          .transform_values { |group|
            group.sort_by { |r| r[:available_date].present? ? Time.parse(r[:available_date]) : Time.at(0) }
          }
          .sort_by { |_, group|
            group.last[:available_date].present? ? Time.parse(group.last[:available_date]) : Time.at(0)
          }
          .reverse
          .flat_map { |_, group| group }
    end

    def fetch_documents_parallel(refs)
      pool = Concurrent::FixedThreadPool.new([ refs.size, MAX_PARALLEL ].min)
      promises = refs.map do |ref|
        Concurrent::Promises.future_on(pool) { fetch_single(ref) }
      end
      Concurrent::Promises.zip(*promises).value!
    ensure
      pool&.shutdown
      pool&.wait_for_termination(10)
    end

    def fetch_single(ref)
      service = ref[:provider] == :pinwheel ? @pinwheel_service : @argyle_service
      bytes, content_type = service.fetch_payroll_document_file(file_url: ref[:file_url])
      { bytes: bytes, content_type: content_type.to_s }
    end

    def normalize_to_pdf(doc)
      return nil unless doc

      case doc[:content_type]
      when ->(ct) { ct.start_with?(SUPPORTED_PDF_PREFIX) }
        doc[:bytes]
      when ->(ct) { ct.start_with?(SUPPORTED_IMAGE_PREFIX) }
        image_to_pdf(doc[:bytes], doc[:content_type])
      else
        Rails.logger.warn(
          "PaystubsPdfService: skipping document with unsupported content-type=#{doc[:content_type]}"
        )
        nil
      end
    end

    def image_to_pdf(bytes, content_type)
      data_uri = "data:#{content_type};base64,#{Base64.strict_encode64(bytes)}"
      html = <<~HTML
        <html>
          <head>
            <style>
              @page { margin: 0; }
              body { margin: 0; padding: 0; }
              img { width: 100%; height: 100vh; object-fit: contain; display: block; }
            </style>
          </head>
          <body><img src="#{data_uri}" /></body>
        </html>
      HTML
      pdf = WickedPdf.new.pdf_from_string(html)
      return nil if pdf.blank?
      pdf
    rescue => e
      Rails.logger.warn("PaystubsPdfService: image wrap failed (#{e.class}: #{e.message}); skipping page")
      nil
    end

    def generate_caseworker_cover
      groups = @aggregator_report.employer_names_by_image_presence

      html = ApplicationController.renderer.render(
        template: "aggregators/paystubs_pdf/caseworker_cover",
        formats: [ :pdf ],
        layout: "layouts/pdf",
        locals: {
          current_agency: @current_agency,
          cbv_flow: @cbv_flow,
          aggregator_report: @aggregator_report,
          employers_with_images: groups[:with],
          employers_without_images: groups[:without]
        }
      )

      WickedPdf.new.pdf_from_string(html).presence
    end

    def prepend_pdf(front_bytes, back_bytes)
      target = CombinePDF.new
      target << CombinePDF.parse(front_bytes)
      target << CombinePDF.parse(back_bytes)
      target.to_pdf
    end

    def merge(pdf_parts)
      target = CombinePDF.new
      pdf_parts.each { |bytes| target << CombinePDF.parse(bytes) }
      target.to_pdf
    end

    def page_count(bytes)
      CombinePDF.parse(bytes).pages.count
    rescue => e
      Rails.logger.warn("PaystubsPdfService: page count failed: #{e.class}: #{e.message}")
      0
    end
  end
end
