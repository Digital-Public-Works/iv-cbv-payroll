class Cbv::PreviewController < ApplicationController
  include NonProductionAccessible
  include Cbv::AggregatorDataHelper

  layout "preview"

  before_action :ensure_non_production_environment
  before_action :setup_preview_flow
  before_action :override_has_presumed_usable_account
  before_action :set_aggregator_report, only: %i[payment_details summary submit submit_pdf_as_html paystubs paystubs_pdf_as_html validation_failures transmitted_json]
  before_action :relax_csp_for_html_preview

  helper_method :current_agency, :employer_name, :gross_pay, :employment_start_date,
    :employment_end_date, :employment_status, :pay_frequency, :compensation_unit,
    :compensation_amount, :account_comment, :has_income_data?, :has_consent,
    :agency_url, :next_path, :get_comment_by_account_id, :count_of_valid_accounts,
    :show_all_applicant_fields?, :applicant_field_names

  def employer_search
    @query = params[:query] || ""
    @employers = []
    @has_payroll_account = @cbv_flow.payroll_accounts.any?
    @selected_tab = params[:type] || "payroll"

    render_as("employer_searches")
  end

  def synchronizations
    @payroll_account = @cbv_flow.payroll_accounts.first
    # Set params that the view expects
    params[:user] = { account_id: @payroll_account.aggregator_account_id }

    render_as("synchronizations")
  end

  def synchronization_failures
    render_as("synchronization_failures")
  end

  def validation_failures
    @payroll_account = @cbv_flow.payroll_accounts.first
    # Set params that the view expects
    params[:user] = { account_id: @payroll_account.aggregator_account_id }

    render_as("validation_failures")
  end

  def payment_details
    @payroll_account = @cbv_flow.payroll_accounts.first
    # Set params that the view expects
    params[:user] = { account_id: @payroll_account.aggregator_account_id }

    result = Aggregators::AccountReportService.new(@aggregator_report, @payroll_account).validate
    unless result.valid?
      return render_as("validation_failures")
    end
    @payroll_account_report = result.account_report

    @is_w2_worker = @payroll_account_report.employment&.employment_type == :w2
    @account_comment = account_comment

    render_as("payment_details")
  end

  def summary
    render_as("summaries")
  end

  def missing_results
    render_as("missing_results")
  end

  def submit
    respond_to do |format|
      format.html do
        render_as("submits")
      end
      format.pdf do
        render pdf: "#{@cbv_flow.id}",
          template: "cbv/submits/show",
          formats: [ :pdf ],
          layout: "pdf",
          locals: {
            is_caseworker: is_not_production? && params[:is_caseworker] == "true",
            aggregator_report: @aggregator_report,
            current_agency: current_agency
          },
          footer: { right: t("cbv.submits.show.pdf.footer.page_footer"), font_size: 10 },
          margin: {
            top: 10,
            bottom: 10,
            left: 10,
            right: 10
          }
      end
    end
  end

  def entry
    render_as("entries")
  end

  def applicant_information
    render_as("applicant_informations")
  end

  def landing_page
    params[:context] = PartnerAttributeUsage::LANDING_PAGE
    render_as("landing_pages")
  end

  def add_job
    render_as("add_jobs")
  end

  def other_job
    render_as("other_jobs")
  end

  def expired_invitation
    render_as("expired_invitations")
  end

  def session_timeout
    render template: "cbv/sessions/timeout"
  end

  def success
    @cbv_flow.confirmation_code ||= "PREVIEW0000"
    @invitation_link = root_url
    render_as("successes")
  end

  # Renders the JSON payload that would be transmitted to the partner agency
  # (the same hash built by CbvFlowToJson for the webhook/JSON transmitters).
  # Useful for previewing how the sensitive-output toggles (Full SSN, direct
  # deposit last 4) change what actually gets sent.
  def transmitted_json
    @payroll_account = @cbv_flow.payroll_accounts.first
    @json_payload = CbvFlowToJson.new(@cbv_flow, current_agency, @aggregator_report).to_h
    render template: "cbv/preview/transmitted_json"
  end

  # Renders the caseworker "pay stub images" supplemental file (cover page +
  # any pay stub image pages), forced through the mock Argyle service. Select
  # the state with ?fixture_user= (paystubs_all_images | paystubs_some_images |
  # paystubs_no_images). The no-images fixture renders a cover-only file.
  def paystubs
    result = Aggregators::PaystubsPdfService.new(
      cbv_flow: @cbv_flow,
      argyle_service: argyle,
      pinwheel_service: pinwheel,
      current_agency: current_agency,
      aggregator_report: @aggregator_report
    ).generate

    send_data result.content,
      filename: "#{@cbv_flow.id}_paystubs.pdf",
      type: "application/pdf",
      disposition: "inline"
  rescue Aggregators::PaystubsPdfService::NoPaystubsError => e
    render plain: "No pay stub images file generated: #{e.message}", status: :ok
  end

  def paystubs_pdf_as_html
    groups = @aggregator_report.employer_names_by_image_presence

    html_content = render_to_string(
      template: "aggregators/paystubs_pdf/caseworker_cover",
      formats: [ :pdf ],
      layout: "pdf",
      locals: {
        current_agency: current_agency,
        cbv_flow: @cbv_flow,
        aggregator_report: @aggregator_report,
        employers_with_images: groups[:with],
        employers_without_images: groups[:without]
      }
    )

    render html: html_content.html_safe, layout: "preview"
  end

  def submit_pdf_as_html
    # Render the PDF template as HTML for debugging (no wkhtmltopdf conversion)
    is_caseworker = is_not_production? && params[:is_caseworker] == "true"

    # Render the PDF template and layout manually
    html_content = render_to_string(
      template: "cbv/submits/show",
      formats: [ :pdf ],
      layout: "pdf",
      locals: {
        is_caseworker: is_caseworker,
        aggregator_report: @aggregator_report,
        # See #submit: pass the preview agency so toggles apply to the report.
        current_agency: current_agency
      }
    )

    # Wrap in preview layout for consistency
    render html: html_content.html_safe, layout: "preview"
  end

  private

  def show_translate_button?
    true
  end

  def relax_csp_for_html_preview
    # Allow inline styles for the HTML preview (development CSS is inlined)
    request.content_security_policy.style_src :self, :unsafe_inline
  end

  def override_has_presumed_usable_account
    valid_count = count_of_valid_accounts

    @cbv_flow.define_singleton_method(:has_presumed_usable_account?) do
      valid_count > 0
    end
    @cbv_flow.define_singleton_method(:accounts_presumed_usable) do
      payroll_accounts.first(valid_count)
    end
  end

  def render_as(controller_name)
    # Modify lookup context prefixes to include the target controller's views
    @_lookup_context&.prefixes&.unshift("cbv/#{controller_name}")
    render template: "cbv/#{controller_name}/show"
  end

  def ensure_non_production_environment
    unless is_not_production?
      render plain: "Preview routes are only available in non-production environments", status: :forbidden
    end
  end

  def setup_preview_flow
    client_agency_id = params[:client_agency_id] || "sandbox"

    # Validate client_agency_id
    unless ClientAgencyConfig.client_agency_ids.include?(client_agency_id)
      return render plain: "Invalid client_agency_id", status: :unprocessable_content
    end

    # Create or reuse test data
    @cbv_flow = create_synced_flow(client_agency_id)
    @cbv_applicant = @cbv_flow.cbv_applicant
  end

  def argyle_account_id
    # Dynamically get account ID from the selected fixture user's data
    # File.basename strips any directory or absolute-path components so a
    # crafted fixture_user cannot escape the fixtures directory.
    fixture_user = File.basename(params[:fixture_user].presence || "bob")
    fixture_path = Rails.root.join("spec", "support", "fixtures", "argyle", fixture_user, "request_account.json")

    if File.exist?(fixture_path)
      account_data = JSON.parse(File.read(fixture_path))
      account_data["id"]
    else
      # Fallback to Bob's ID if fixture doesn't exist
      "019571bc-2f60-3955-d972-dbadfe0913a8"
    end
  end

  # All account IDs for the selected fixture user (multi-employer fixtures list
  # several under request_accounts.json). Falls back to the single account so
  # existing single-employer fixtures behave exactly as before.
  def argyle_account_ids
    fixture_user = File.basename(params[:fixture_user].presence || "bob")
    accounts_path = Rails.root.join("spec", "support", "fixtures", "argyle", fixture_user, "request_accounts.json")

    if File.exist?(accounts_path)
      results = JSON.parse(File.read(accounts_path))["results"]
      ids = Array(results).filter_map { |a| a["id"] }
      return ids if ids.any?
    end

    [ argyle_account_id ]
  end

  def create_synced_flow(client_agency_id)
    cbv_applicant = CbvApplicant.create!(
      client_agency_id: client_agency_id,
      partner_identifier: "PREVIEW123",
      custom_attributes: { "first_name" => "Preview", "last_name" => "User" },
      snap_application_date: Date.current
    )

    cbv_flow = CbvFlow.create!(
      client_agency_id: client_agency_id,
      cbv_applicant: cbv_applicant,
      consented_to_authorized_use_at: Time.current
    )

    # Create a fully synced payroll account per employer in the fixture, so
    # multi-employer fixtures render several employers on the report.
    argyle_account_ids.each do |account_id|
      payroll_account = PayrollAccount::Argyle.create!(
        cbv_flow: cbv_flow,
        aggregator_account_id: account_id,
        supported_jobs: %w[accounts income paystubs employment identity],
        synchronization_status: :succeeded,
        report_status: :useful
      )

      # Create successful webhook events
      [
        { event_name: "accounts.connected", event_outcome: "success" },
        { event_name: "identities.added", event_outcome: "success" },
        { event_name: "paystubs.fully_synced", event_outcome: "success" }
      ].each do |event|
        WebhookEvent.create!(
          payroll_account: payroll_account,
          event_name: event[:event_name],
          event_outcome: event[:event_outcome]
        )
      end
    end

    cbv_flow
  end

  def current_agency
    return unless @cbv_flow.present? && @cbv_flow.client_agency_id.present?

    @current_agency ||= PreviewAgencyConfig.new(
      ClientAgencyConfig.instance[@cbv_flow.client_agency_id],
      include_full_ssn: params[:include_full_ssn] == "true",
      include_direct_deposit_last_4: params[:include_direct_deposit_last_4] == "true",
      include_paystubs: params[:include_paystubs] == "true"
    )
  end

  # Wraps the real agency config so preview-only toggles can override the
  # sensitive-output flags without mutating the shared, cached config instance.
  class PreviewAgencyConfig < SimpleDelegator
    attr_reader :include_full_ssn, :include_direct_deposit_last_4, :include_paystubs

    def initialize(agency, include_full_ssn: false, include_direct_deposit_last_4: false, include_paystubs: false)
      super(agency)
      @include_full_ssn = include_full_ssn
      @include_direct_deposit_last_4 = include_direct_deposit_last_4
      @include_paystubs = include_paystubs
    end
  end

  def argyle
    # Force mock environment for preview with selected fixture user
    fixture_user = params[:fixture_user] || "bob"
    Aggregators::Sdk::ArgyleService.new(:mock, fixture_user: fixture_user)
  end

  def pinwheel
    # Force mock environment for preview (if needed)
    Aggregators::Sdk::PinwheelService.new(:mock) rescue nil
  end

  # Helper methods for payment_details
  def has_income_data?
    @payroll_account&.job_succeeded?("income")
  end

  def has_employment_data?
    @payroll_account&.job_succeeded?("employment")
  end

  def has_paystubs_data?
    @payroll_account&.job_succeeded?("paystubs")
  end

  def employer_name
    return I18n.t("cbv.payment_details.show.unknown") unless has_employment_data?
    @payroll_account_report.employment.employer_name
  end

  def employment_start_date
    return I18n.t("cbv.payment_details.show.unknown") unless has_employment_data?
    @payroll_account_report.employment.start_date
  end

  def employment_end_date
    return I18n.t("cbv.payment_details.show.unknown") unless has_employment_data?
    @payroll_account_report.employment.termination_date
  end

  def employment_status
    return I18n.t("cbv.payment_details.show.unknown") unless has_employment_data?
    @payroll_account_report.employment.status&.humanize
  end

  def pay_frequency
    return I18n.t("cbv.payment_details.show.unknown") unless has_income_data?
    @payroll_account_report.income.pay_frequency&.humanize
  end

  def compensation_unit
    return I18n.t("cbv.payment_details.show.unknown") unless has_income_data?
    @payroll_account_report.income.compensation_unit
  end

  def compensation_amount
    return I18n.t("cbv.payment_details.show.unknown") unless has_income_data?
    @payroll_account_report.income.compensation_amount
  end

  def gross_pay
    return I18n.t("cbv.payment_details.show.unknown") unless has_paystubs_data?
    @payroll_account_report.paystubs
      .map { |paystub| paystub.gross_pay_amount.to_i }
      .reduce(:+)
  end

  def account_comment
    ""
  end

  # Helper methods for submits
  def has_consent
    @cbv_flow.consented_to_authorized_use_at.present?
  end

  def agency_url
    current_agency&.agency_contact_website
  end

  def next_path
    ""
  end

  def get_comment_by_account_id(account_id)
    { "comment" => nil, "updated_at" => nil }
  end

  def count_of_valid_accounts
    (params[:count_of_valid_accounts] || 1).to_i
  end

  # preview - show it all
  def show_all_applicant_fields?
    true
  end

  def applicant_field_names
    context = params[:context].presence || PartnerAttributeUsage::APPLICANT_INPUT_PAGE
    current_agency.attribute_names_for(context)
  end
end
