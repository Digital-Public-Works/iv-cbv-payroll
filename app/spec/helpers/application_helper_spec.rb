require "rails_helper"

RSpec.describe ApplicationHelper do
  describe "#new_relic_browser_timing_header" do
    let(:nonce) { "abc123" }
    let(:nr_snippet) do
      %(\n<script type="text/javascript" nonce="#{nonce}">window.NREUM||(NREUM={});NREUM.info={}</script>) +
        %(\n<script type="text/javascript" nonce="#{nonce}">/* loader */</script>)
    end

    before do
      allow(helper).to receive(:content_security_policy_nonce).and_return(nonce)
    end

    it "passes the CSP nonce and marks every script so Turbo won't re-run it" do
      allow(NewRelic::Agent).to receive(:browser_timing_header).with(nonce).and_return(nr_snippet)

      html = helper.new_relic_browser_timing_header

      expect(html.scan("<script").size).to eq(3)
      expect(html.scan('<script data-turbo-eval="false" type="text/javascript" nonce="abc123">').size).to eq(3)
      expect(html).to be_html_safe
    end

    it "sets up URL masking before the agent's own scripts, so invitation tokens aren't reported" do
      allow(NewRelic::Agent).to receive(:browser_timing_header).with(nonce).and_return(nr_snippet)

      html = helper.new_relic_browser_timing_header

      expect(html.index('Object.defineProperty(nreum, "init"')).to be < html.index("NREUM.info")
      expect(html).to include('{ regex: /\/start\/[^\/?#]+/g, replacement: "/start/[token]" }')
      expect(html).to include('{ regex: /([?&]token=)[^&#]+/g, replacement: "$1[token]" }')
    end

    it "renders nothing when the agent returns no snippet" do
      allow(NewRelic::Agent).to receive(:browser_timing_header).and_return("")

      expect(helper.new_relic_browser_timing_header).to eq("")
    end
  end

  describe "#agency_translation" do
    let(:current_agency) { ClientAgencyConfig.instance["sandbox"] }
    let(:available_translations) { <<~YAML }
        some_prefix:
          sandbox: some string
          default: default string
      YAML

    before do
      without_partial_double_verification do
        allow(helper).to receive(:current_agency).and_return(current_agency)
      end
    end

    around do |example|
      # Replace our actual I18n strings with the ones specified in the test
      # variable (available_translations) above.
      previous_backend = I18n.backend
      I18n.backend = I18n::Backend::Simple.new
      I18n.backend.store_translations(:en, YAML.load(available_translations))
      example.run
      I18n.backend = previous_backend
    end

    context "when the current_agency is specified" do
      it "uses the translation for the proper key" do
        expect(helper.agency_translation("some_prefix")).to eq("some string")
      end

      context "when there is not a translation for that client agency" do
        let(:current_agency) { ClientAgencyConfig.instance["applesauce"] }

        it "uses the translation for the default key" do
          expect(helper.agency_translation("some_prefix")).to eq("default string")
        end
      end
    end

    context "when the current_agency is nil" do
      let(:current_agency) { nil }

      it "uses the translation for the default key" do
        expect(helper.agency_translation("some_prefix")).to eq("default string")
      end
    end

    context "when there are variables to interpolate" do
      let(:available_translations) { <<~YAML }
        some_prefix:
          sandbox: some %{variable}
          default: default string
      YAML

      it "interpolates the variables" do
        expect(helper.agency_translation("some_prefix", variable: "string")).to eq("some string")
      end
    end

    context "when the key ends with _html" do
      let(:available_translations) { <<~YAML }
        some_prefix_html:
          sandbox: some %{variable} text
          default: some <strong>bold</strong> text
      YAML

      it "marks the string as HTML safe" do
        without_partial_double_verification do
          allow(helper).to receive(:current_agency).and_return(nil)
        end
        expect(helper.agency_translation("some_prefix_html")).to eq("some <strong>bold</strong> text")
        expect(helper.agency_translation("some_prefix_html")).to be_html_safe
      end

      context "when interpolating a variable" do
        let(:current_agency) { ClientAgencyConfig.instance["sandbox"] }

        it "sanitizes input parameters" do
          expect(helper.agency_translation("some_prefix_html", variable: "<strong>bold</strong>"))
            .to eq("some &lt;strong&gt;bold&lt;/strong&gt; text")
          expect(helper.agency_translation("some_prefix_html")).to be_html_safe
        end

        it "does not sanitize html_safe input parameters" do
          expect(helper.agency_translation("some_prefix_html", variable: "<strong>bold</strong>".html_safe))
            .to eq("some <strong>bold</strong> text")
          expect(helper.agency_translation("some_prefix_html")).to be_html_safe
        end
      end
    end

    context "when the translation is missing in development" do
      let(:current_agency) { nil }

      before do
        allow(Rails.env).to receive(:development?).and_return(true)
      end

      it "raises for a non-optional key" do
        expect { helper.agency_translation("missing_prefix") }
          .to raise_error(/Missing agency translation/)
      end

      it "returns blank without raising for an optional key" do
        expect(helper.agency_translation("shared.agency_acronym")).to be_blank
      end
    end
  end

  describe "#has_acronym?" do
    before do
      allow(helper).to receive(:agency_translation).with("shared.agency_acronym").and_return(acronym)
    end

    context "when the acronym is set" do
      let(:acronym) { "ACME" }

      it "returns true" do
        expect(helper.has_acronym?).to be true
      end
    end

    context "when the acronym is blank" do
      let(:acronym) { "" }

      it "returns false" do
        expect(helper.has_acronym?).to be false
      end
    end

    context "when the acronym is never set" do
      let(:acronym) { nil }

      it "returns false" do
        expect(helper.has_acronym?).to be false
      end
    end
  end

  describe "#agency_acronym_or_full_name" do
    before do
      allow(helper).to receive(:agency_translation).with("shared.agency_full_name").and_return("Full Agency Name")
      allow(helper).to receive(:agency_translation).with("shared.agency_acronym").and_return(acronym)
    end

    context "when the partner has an acronym" do
      let(:acronym) { "ACME" }

      it "returns the acronym" do
        expect(helper.agency_acronym_or_full_name).to eq("ACME")
      end
    end

    context "when the partner has no acronym" do
      let(:acronym) { nil }

      it "returns the full agency name" do
        expect(helper.agency_acronym_or_full_name).to eq("Full Agency Name")
      end
    end
  end

  describe "#agency_name_with_acronym" do
    before do
      allow(helper).to receive(:agency_translation).with("shared.agency_full_name").and_return("ACME Corporation")
      allow(helper).to receive(:agency_translation).with("shared.agency_acronym").and_return(acronym)
    end

    context "when the partner has a distinct acronym" do
      let(:acronym) { "ACME" }

      it "renders the full name with the acronym in parentheses" do
        expect(helper.agency_name_with_acronym).to eq("ACME Corporation (ACME)")
      end
    end

    context "when the partner has no acronym" do
      let(:acronym) { nil }

      it "renders just the full name, with no parentheses" do
        expect(helper.agency_name_with_acronym).to eq("ACME Corporation")
      end
    end
  end

  describe "#agency_logo_alt_text" do
    before do
      allow(helper).to receive(:agency_translation).with("shared.agency_full_name").and_return("Full Agency Name")
      allow(helper).to receive(:agency_translation).with("shared.agency_acronym").and_return(acronym)
    end

    context "when the partner has an acronym" do
      let(:acronym) { "DHS" }

      it "returns the acronym followed by 'Logo'" do
        expect(helper.agency_logo_alt_text).to eq("DHS Logo")
      end
    end

    context "when the partner has no acronym" do
      let(:acronym) { nil }

      it "falls back to the full agency name followed by 'Logo'" do
        expect(helper.agency_logo_alt_text).to eq("Full Agency Name Logo")
      end
    end
  end

  describe "#encourage_link_sharing?" do
    before do
      without_partial_double_verification do
        allow(helper).to receive(:current_agency).and_return(current_agency)
      end
    end

    context "when the agency encourages link sharing" do
      let(:current_agency) { instance_double(ClientAgencyConfig::ClientAgency, encourage_link_sharing: true) }

      it "returns true" do
        expect(helper.encourage_link_sharing?).to be true
      end
    end

    context "when the agency does not encourage link sharing" do
      let(:current_agency) { instance_double(ClientAgencyConfig::ClientAgency, encourage_link_sharing: false) }

      it "returns false" do
        expect(helper.encourage_link_sharing?).to be false
      end
    end

    context "when there is no current agency" do
      let(:current_agency) { nil }

      it "returns true" do
        expect(helper.encourage_link_sharing?).to be true
      end
    end
  end

  describe "#allow_user_comment?" do
    before do
      without_partial_double_verification do
        allow(helper).to receive(:current_agency).and_return(current_agency)
      end
    end

    context "when the agency allows user comments" do
      let(:current_agency) { instance_double(ClientAgencyConfig::ClientAgency, allow_user_comment: true) }

      it "returns true" do
        expect(helper.allow_user_comment?).to be true
      end
    end

    context "when the agency does not allow user comments" do
      let(:current_agency) { instance_double(ClientAgencyConfig::ClientAgency, allow_user_comment: false) }

      it "returns false" do
        expect(helper.allow_user_comment?).to be false
      end
    end

    context "when there is no current agency" do
      let(:current_agency) { nil }

      it "returns true" do
        expect(helper.allow_user_comment?).to be true
      end
    end
  end

  describe "#allow_outside_jobs?" do
    before do
      without_partial_double_verification do
        allow(helper).to receive(:current_agency).and_return(current_agency)
      end
    end

    context "when the agency asks about outside jobs" do
      let(:current_agency) { instance_double(ClientAgencyConfig::ClientAgency, allow_outside_jobs: true) }

      it "returns true" do
        expect(helper.allow_outside_jobs?).to be true
      end
    end

    context "when the agency does not ask about outside jobs" do
      let(:current_agency) { instance_double(ClientAgencyConfig::ClientAgency, allow_outside_jobs: false) }

      it "returns false" do
        expect(helper.allow_outside_jobs?).to be false
      end
    end

    context "when there is no current agency" do
      let(:current_agency) { nil }

      it "returns true" do
        expect(helper.allow_outside_jobs?).to be true
      end
    end
  end

  describe "#agency_website_link" do
    let(:url) { "https://compass.example.gov" }
    let(:current_agency) do
      sandbox = PartnerConfig.find_by(partner_id: "sandbox")
      instance_double(ClientAgencyConfig::ClientAgency, id: "sandbox", agency_contact_website: url,
                      partner_config_id: sandbox&.id, config_version: sandbox&.updated_at)
    end

    before do
      without_partial_double_verification do
        allow(helper).to receive(:current_agency).and_return(current_agency)
      end
    end

    it "builds an external link labeled with the default 'the … website' wording" do
      result = helper.agency_website_link
      expect(result).to include(%(href="#{url}"), 'target="_blank"', 'rel="noopener noreferrer"', "the VMI website")
      expect(result).to be_html_safe
    end

    it "includes the launch icon and sr-only 'opens in a new tab' text" do
      result = helper.agency_website_link
      expect(result).to include("usa-icon", "svg#launch", "usa-sr-only", "Opens in a new tab")
    end

    it "uses a custom label when provided" do
      expect(helper.agency_website_link(label: "Acme")).to include("Acme")
    end

    context "when the agency has no website" do
      let(:url) { nil }

      it "returns the label as plain text with no link" do
        expect(helper.agency_website_link(label: "Acme")).to eq("Acme")
      end
    end
  end

  describe "#agency_translation with a relative (leading-dot) key" do
    let(:current_agency) { ClientAgencyConfig.instance["sandbox"] }

    before do
      without_partial_double_verification do
        allow(helper).to receive(:current_agency).and_return(current_agency)
      end
      # Set by ActionView during template rendering; scopes leading-dot keys.
      helper.instance_variable_set(:@virtual_path, "cbv/entries/show")
    end

    it "expands the relative key so a full-key DB translation is used" do
      partner = PartnerConfig.find_by(partner_id: "sandbox")
      PartnerTranslation.create!(
        partner_config: partner,
        locale: "en",
        key: "cbv.entries.show.checkbox",
        value: "DB checkbox label"
      )

      expect(helper.agency_translation(".checkbox")).to eq("DB checkbox label")
    end
  end

  describe "#feedback_form_url" do
    let(:current_agency) { nil }
    let(:params) { {} }

    before do
      allow(helper).to receive(:params).and_return(params)
      without_partial_double_verification do
        allow(helper).to receive(:current_agency).and_return(current_agency)
      end
    end

    context "on a CBV flow application page" do
      let(:params) { { controller: "cbv/summaries" } }
      let(:current_agency) { ClientAgencyConfig.instance["sandbox"] }

      it "shows the applicant-facing Google Form" do
        expect(helper.feedback_form_url).to eq(ApplicationHelper::APPLICANT_FEEDBACK_FORM)
      end
    end
  end

  describe "#coalesce_to_completed" do
    it "returns succeeded when the status is failed" do
      expect(helper.coalesce_to_completed(:failed)).to eq(:completed)
    end

    it "returns in progress when the status is in progress" do
      expect(helper.coalesce_to_completed(:in_progress)).to eq(:in_progress)
    end
  end

  describe "#paystubs_indicator_status" do
    let(:cbv_flow) { create(:cbv_flow) }

    context "when the account has not fully synced" do
      # A gig account whose paystubs have already succeeded but whose gigs are
      # still syncing: has_fully_synced? is false because gigs remain in
      # progress. The indicator must keep spinning rather than showing "done".
      let(:payroll_account) do
        create(:payroll_account, :argyle, cbv_flow: cbv_flow).tap do |account|
          create(:webhook_event, payroll_account: account, event_name: "paystubs.fully_synced", event_outcome: "success")
        end
      end

      it "reports in_progress even though paystubs succeeded" do
        expect(payroll_account.job_status("paystubs")).to eq(:succeeded)
        expect(payroll_account.has_fully_synced?).to be(false)
        expect(helper.paystubs_indicator_status(payroll_account)).to eq(:in_progress)
      end
    end

    context "when the account has fully synced" do
      let(:payroll_account) { create(:payroll_account, :argyle_fully_synced, cbv_flow: cbv_flow) }

      it "reports the underlying paystubs job status" do
        expect(payroll_account.has_fully_synced?).to be(true)
        expect(helper.paystubs_indicator_status(payroll_account)).to eq(payroll_account.job_status("paystubs"))
      end
    end
  end

  describe "#get_age_range" do
    let(:now) { Date.new(2025, 5, 15) }

    it "returns nil for invalid date input" do
      expect(helper.get_age_range("invalid-date")).to be_nil
    end

    it "returns nil for invalid date input (from paylocity) before the current day of year" do
      expect(helper.get_age_range("--01-02", now: now)).to be_nil
    end

    it "returns nil for invalid date input (from paylocity)" do
      expect(helper.get_age_range("--12-30", now: now)).to be_nil
    end

    it "returns age range when the date of birth is a string" do
      expect(helper.get_age_range("1990-01-01", now: now)).to eq("30-39")
    end

    it "returns '0-18' for a date of birth 10 years ago" do
      date_of_birth = (now - 10.years)
      expect(helper.get_age_range(date_of_birth, now: now)).to eq("0-18")
    end

    it "returns '19-25' for a date of birth 20 years ago" do
      date_of_birth = (now - 20.years)
      expect(helper.get_age_range(date_of_birth, now: now)).to eq("19-25")
    end

    it "returns '90+' for a date of birth 95 years ago" do
      date_of_birth = (now - 95.years)
      expect(helper.get_age_range(date_of_birth, now: now)).to eq("90+")
    end
  end

  describe "#field_error_alert_id" do
    it "returns the slim alert id when the error is for the field" do
      flash[:slim_alert] = { "type" => "error", "field" => "additional_jobs", "message" => "x" }
      expect(helper.field_error_alert_id(:additional_jobs)).to eq(ApplicationHelper::SLIM_ALERT_ID)
    end

    it "accepts symbol keys" do
      flash[:slim_alert] = { type: "error", field: "additional_jobs" }
      expect(helper.field_error_alert_id(:additional_jobs)).to eq(ApplicationHelper::SLIM_ALERT_ID)
    end

    it "returns nil for a different field" do
      flash[:slim_alert] = { "type" => "error", "field" => "has_other_jobs" }
      expect(helper.field_error_alert_id(:additional_jobs)).to be_nil
    end

    it "returns nil for a non-error alert" do
      flash[:slim_alert] = { "type" => "info", "field" => "additional_jobs" }
      expect(helper.field_error_alert_id(:additional_jobs)).to be_nil
    end

    it "returns nil with no alert" do
      expect(helper.field_error_alert_id(:additional_jobs)).to be_nil
    end
  end
end
