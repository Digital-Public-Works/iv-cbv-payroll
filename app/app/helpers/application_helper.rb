module ApplicationHelper
  NEW_RELIC_URL_MASKING_SCRIPT = <<~'JS'.squish.freeze
    (function(){
      var nreum = window.NREUM = window.NREUM || {};
      var rules = [
        { regex: /\/start\/[^\/?#]+/g, replacement: "/start/[token]" },
        { regex: /([?&]token=)[^&#]+/g, replacement: "$1[token]" }
      ];
      var init = nreum.init;
      Object.defineProperty(nreum, "init", {
        configurable: true,
        enumerable: true,
        get: function(){ return init; },
        set: function(value){
          if (value && !value.obfuscate) { value.obfuscate = rules; }
          init = value;
        }
      });
    })();
  JS

  # render browser snippet, auto-instrument is turned off to reduce noise
  def new_relic_browser_timing_header
    return "" unless defined?(NewRelic::Agent)

    nonce = content_security_policy_nonce
    snippet = NewRelic::Agent.browser_timing_header(nonce).to_s
    return "" if snippet.blank?

    masking = content_tag(:script, NEW_RELIC_URL_MASKING_SCRIPT.html_safe, type: "text/javascript", nonce: nonce)

    # The masking script, then the agent's two <script> tags (NREUM config +
    # loader); mark them all so Turbo won't re-run them.
    (masking + snippet.html_safe).gsub("<script", '<script data-turbo-eval="false"').html_safe
  end

  def current_agency?(client_agency_id)
    return false if current_agency.nil?

    current_agency.id.to_sym == client_agency_id.to_sym
  end

  # Render a translation that is specific to the current client agency. Define
  # client agency-specific translations as:
  #
  # foo:
  #   az_des: Some String
  #   pa_dhs: Other String
  #   default: Default String
  #
  # Then call this method with, `agency_translation("foo")` and it will attempt
  # to render the nested translation according to the client agency returned by a
  # `current_agency` method defined by your controller/mailer. If the translation
  # is either missing or there is no current client agency, it will attempt to render a
  # "default" key.
  def agency_translation(i18n_base_key, **options)
    agency_translation_for(current_agency, i18n_base_key, **options)
  end

  # TODO: prototype allows 'optional' to demonstrate, should ensure all translations are present if this goes to prod
  def agency_translation_for(agency, i18n_base_key, optional: false, **options)
    # Relative (leading-dot) keys are scoped to the current template's path.
    # Expand them up front so the database lookup — which stores full keys like
    # "cbv.entries.show.checkbox" — can match. Without this, DB overrides
    # silently fail for relative-key call sites and the YAML value is always used.
    i18n_base_key = scope_key_by_partial(i18n_base_key) if i18n_base_key.start_with?(".")

    if i18n_base_key.include?("{agency}")
      i18n_key = agency ? i18n_base_key.gsub("{agency}", agency.id) : nil
      default_key = i18n_base_key.gsub("{agency}", "default")
    else
      default_key = "#{i18n_base_key}.default"
      i18n_key =
        if agency
          "#{i18n_base_key}.#{agency.id}"
        else
          default_key
        end
    end
    is_html_key = /(?:_|\b)html\z/.match?(i18n_base_key)
    if is_html_key
      options.each do |name, value|
        next if name == :count && value.is_a?(Numeric)

        # Sanitize values being interpolated into this string.
        options[name] = ERB::Util.html_escape(value.to_s)
      end
    end

    # Look for the translation in the database first; if not found there, look in the locale files.
    # Expand leading-dot ("lazy") keys (e.g. ".checkbox") to their fully-qualified path first,
    # because DB translations are stored under the full key (e.g. "cbv.entries.show.checkbox").
    # Without this, a partial key would never match a DB row and would silently fall back to YAML.
    translated = db_translation_for(agency, scope_key_by_partial(i18n_key), **options) ||
      db_translation_for(agency, scope_key_by_partial(i18n_base_key), **options)

    translated ||= if I18n.exists?(scope_key_by_partial(i18n_key))
                     t(i18n_key, **options)
                   elsif I18n.exists?(scope_key_by_partial(default_key))
                     t(default_key, **options)
                   end

    if translated.blank? && Rails.env.development? && !optional &&
        !ClientAgencyConfig::OPTIONAL_TRANSLATION_KEYS.include?(i18n_base_key)
      raise "Missing agency translation: #{i18n_key} (base: #{i18n_base_key}, default: #{default_key})"
    end

    # Mark as html_safe if the base key ends with `_html`.
    #
    # We have to replicate the logic from ActiveSupport::HtmlSafeTranslation
    # because the base key is the one that ends with "_html", not the one we
    # ultimately pass into the translation library.
    if is_html_key && translated.present?
      translated.html_safe
    else
      translated
    end
  end

  # `shared.agency_acronym` is optional (see ClientAgencyConfig::OPTIONAL_TRANSLATION_KEYS)
  def has_acronym?
    agency_translation("shared.agency_acronym").present?
  end

  # The agency acronym when the partner has one, otherwise the full agency name.
  def agency_acronym_or_full_name
    if has_acronym?
      agency_translation("shared.agency_acronym")
    else
      agency_translation("shared.agency_full_name")
    end
  end

  def agency_acronym_or_full_name_for(agency)
    agency_translation_for(agency, "shared.agency_acronym").presence ||
      agency_translation_for(agency, "shared.agency_full_name")
  end

  # Agency name with its acronym in parentheses (e.g. "West Carolina Department of Public Health (WC-DPH)").
  # Partners with no acronym render just the full name, with no parens.
  def agency_name_with_acronym
    full_name = agency_translation("shared.agency_full_name")
    return full_name unless has_acronym?

    "#{full_name} (#{agency_translation("shared.agency_acronym")})"
  end

  # Whether to show household link-sharing prompts. Defaults to true when there
  # is no current agency (e.g. the partner was deactivated mid-flow).
  def encourage_link_sharing?
    current_agency.nil? || current_agency.encourage_link_sharing
  end

  # Whether the applicant can add comments about each job. Defaults to true when
  # there is no current agency.
  def allow_user_comment?
    current_agency.nil? || current_agency.allow_user_comment
  end

  # Whether to ask about jobs the applicant will verify outside Verify My Income.
  # Defaults to true when there is no current agency.
  def allow_outside_jobs?
    current_agency.nil? || current_agency.allow_outside_jobs
  end

  # A visually-hidden span used to add descriptive context to an otherwise
  # generic visible label (e.g. "Edit" -> "Edit Applicant information").
  def sr_only_span(text)
    content_tag(:span, text, class: "usa-sr-only")
  end

  # Alt text for the agency logo image (e.g. "DHS Logo").
  def agency_logo_alt_text
    "#{agency_acronym_or_full_name} Logo"
  end

  def agency_logo_alt_text_for(agency)
    "#{agency_acronym_or_full_name_for(agency)} Logo"
  end

  # A reusable anchor tag to the agency portal
  def agency_website_link(label: agency_website_link_label)
    url = current_agency&.agency_contact_website
    return label if url.blank?

    render(LinkWithIconComponent.new(
      label,
      url: url,
      icon_position: :trailing,
      target: "_blank",
      rel: "noopener noreferrer"
    ))
  end

  # The text for an agency website link/reference (e.g. "the COMPASS website").
  def agency_website_link_label
    t("shared.agency_website_link_label",
      agency_portal_name: agency_translation("shared.agency_portal_name"))
  end

  private

  # db translations should be forgiving on the keys used.
  # For example, we should be able to find a value under shared.agency_portal_name or shared.agency_portal_name.default or shared.agency_portal_name.{partner_id}.
  # This means that in the relevant value columns, values can be entered naturally, or with a suffix that would be added by agency_translation.
  # The options argument allows the caller to specify a hash for replacing values into %{key} placeholders in the translation string.
  def db_translation(base_key, **options)
    db_translation_for(current_agency, base_key, **options)
  end

  def db_translation_for(agency, base_key, **options)
    return nil unless agency && partner_translations_table_exists?

    partner_config_id = agency.partner_config_id
    return nil unless partner_config_id

    locale = I18n.locale.to_s
    cache_key = PartnerTranslation.cache_key_for(partner_config_id, locale, base_key, version: agency.config_version)

    value = fetch_translation_cache(cache_key) do
      translation = PartnerTranslation.find_by(
        partner_config_id: partner_config_id,
        locale: locale,
        key: base_key
      )

      if translation.nil? && base_key.end_with?(".#{agency.id}")
        translation = PartnerTranslation.find_by(
          partner_config_id: partner_config_id,
          locale: locale,
          key: base_key.delete_suffix(".#{agency.id}")
        )
      end

      if translation.nil? && base_key.end_with?(".default")
        translation = PartnerTranslation.find_by(
          partner_config_id: partner_config_id,
          locale: locale,
          key: base_key.delete_suffix(".default")
        )
      end

      translation&.value
    end

    return nil unless value

    value = value.dup

    options.each { |k, v| value = value.gsub("%{#{k}}", v.to_s) } if options.any?
    value
  end

  def partner_translations_table_exists?
    @@partner_translations_table_exists ||= ActiveRecord::Base.connection.data_source_exists?(:partner_translations)
  end

  TRANSLATION_CACHE_TTL = 10.minutes

  # Caches DB-backed partner config/translation lookups, except in development
  # where the cache is bypassed so edits made directly in the database show up
  # immediately on refresh (a direct DB edit never fires the model's
  # expire_cache callback). Mirrors ClientAgencyConfig's dev-immediate behavior.
  def fetch_translation_cache(cache_key, &block)
    return block.call if Rails.env.development?

    Rails.cache.fetch(cache_key, expires_in: TRANSLATION_CACHE_TTL, &block)
  end

  public

  APPLICANT_FEEDBACK_FORM = "https://docs.google.com/forms/d/e/1FAIpQLSedCtd9Jnyr41dAAQf3jSyhxqcqRrpaDIUI9DcH300Tg53ygA/viewform"
  APPLICANT_SURVEY_FORM = "https://docs.google.com/forms/d/e/1FAIpQLSedCtd9Jnyr41dAAQf3jSyhxqcqRrpaDIUI9DcH300Tg53ygA/viewform"

  def feedback_form_url
    APPLICANT_FEEDBACK_FORM
  end

  def page_title
    parts = [ content_for(:title).presence, t("shared.pilot_name") ].compact
    safe_join(parts, " | ")
  end

  def survey_form_url
    APPLICANT_SURVEY_FORM
  end

  # some job statuses we consider completed even if they failed
  def coalesce_to_completed(status)
    [ :unsupported, :failed ].include?(status) ? :completed : status
  end

  # The paystubs indicator doubles as the synchronization page's overall
  # progress indicator: there is no separate "gigs" indicator, yet a gig
  # account's sync isn't finished until its gigs have returned.
  def sync_indicator_status(payroll_account, job)
    return :in_progress if payroll_account.nil?
    return paystubs_indicator_status(payroll_account) if job == "paystubs"

    coalesce_to_completed(payroll_account.job_status(job))
  end

  def paystubs_indicator_status(payroll_account)
    return :in_progress unless payroll_account.has_fully_synced?

    payroll_account.job_status("paystubs")
  end

  SLIM_ALERT_ID = "slim-alert"

  # Returns the id of the slim alert when it holds an error for the given field
  # (set via `flash[:slim_alert] = { type: "error", field: "..." }`), so the
  # field's controls can reference it with aria-describedby.
  def field_error_alert_id(attribute)
    alert = flash[:slim_alert]
    return unless alert.is_a?(Hash)

    alert = alert.with_indifferent_access
    SLIM_ALERT_ID if alert[:type].to_s == "error" && alert[:field].to_s == attribute.to_s
  end

  def uswds_form_with(model: false, scope: nil, url: nil, format: nil, **options, &block)
    options[:builder] = UswdsFormBuilder
    options[:data] ||= {}
    options[:data][:turbo_frame] = "_top"

    turbo_frame_tag(model) do
      form_with(model: model, scope: scope, url: url, format: format, **options, &block)
    end
  end

  def date_string_to_date(date_string)
    date_string.is_a?(Date) ? date_string : Date.strptime(date_string, "%Y-%m-%d")
  rescue
    nil
  end

  def get_age_range(date_of_birth, now: Date.today)
    dob = date_string_to_date(date_of_birth)
    return nil unless dob

    age = now.year - dob.year
    this_years_birthday = Date.new(now.year, dob.month, dob.day)

    # Subtract 1 if birthday hasn't occurred yet this year
    age -= 1 if now < this_years_birthday

    case age
    when 0..18 then "0-18"
    when 19..25 then "19-25"
    when 26..29 then "26-29"
    when 30..39 then "30-39"
    when 40..49 then "40-49"
    when 50..54 then "50-54"
    when 55..59 then "55-59"
    when 60..64 then "60-64"
    when 65..69 then "65-69"
    when 70..74 then "70-74"
    when 75..79 then "75-79"
    when 80..89 then "80-89"
    when 90.. then "90+"
    end
  end
end
