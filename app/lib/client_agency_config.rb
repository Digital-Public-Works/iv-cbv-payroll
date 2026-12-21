require "yaml"
require_relative "non_production_accessible"

class ClientAgencyConfig
  include NonProductionAccessible

  # These are the only supported number of days we allow an agency to define in
  # the `pay_income_days` configuration option.
  #
  # Every value in this array must have a corresponding partial webhook
  # subscription in ArgyleWebhooksManager in order to properly allow the user
  # to continue as soon as that amount of data has synced.
  #
  # If you add a new entry to this list, also search for
  # 'ninety_days'/'six_months' to see other places you will need to customize.
  VALID_PAY_INCOME_DAYS = [ 90, 182 ]

  # Config cache for partners - changes in an environment will be picked up within this timeframe
  CACHE_TTL_SECONDS = 10.minutes.to_i

  # how often to check for config changes for the requested partner. small indexed query runs every <this many> seconds
  VERSION_CHECK_SECONDS = 5

  # known ids list that helps prevent scanners from continually pinging the database
  # while working through a wordlist
  # Keep this value and the note in lib/tasks/partner_config.rake in sync.
  KNOWN_KEYS_TTL_SECONDS = 60

  # Returned while the schema isn't ready (see #known_keys); never cached.
  NO_KNOWN_KEYS = { partner_ids: Set.new.freeze, domains: {}.freeze }.freeze

  def self.instance
    @instance ||= new(Rails.env.development? || Rails.env.test?)
  end

  def self.reset!
    @instance = nil
  end

  def self.[](client_agency_id)
    instance[client_agency_id]
  end

  def self.client_agency_ids(load_all_agency_configs = false)
    instance.client_agency_ids
  end

  def initialize(load_all_agency_configs)
    @load_all_agency_configs = load_all_agency_configs
    # Configs are loaded lazily, per-agency, the first time each one is requested
    # (see #[]). Nothing is loaded at boot. Each cache holds timestamped entries
    # that expire after CACHE_TTL_SECONDS so DB changes are picked up at runtime.
    # @agencies caches hydrated agencies by partner_id.
    # @known_keys is a snapshot that helps prevent un-needed database hits
    @agencies = {}
    @known_keys = nil
  end

  # Lazily loads and caches a single agency by partner_id, based on the
  # client_agency_id present in the requested URL. The cached entry is reloaded
  # from the database once it is older than CACHE_TTL_SECONDS, so edits to the
  # partner config (or a partner being deactivated/removed) are reflected within
  # that window without a restart.
  #
  # Returns nil when the partner does not exist, is not active in this
  # environment, or fails hard validation (in which case a warning is logged so a
  # single broken partner can't crash the request). Ids that are not in the
  # known-keys snapshot are rejected without querying the database.
  def [](client_agency_id)
    return nil if client_agency_id.blank?

    entry = @agencies[client_agency_id]
    return entry[:agency] if entry && fresh?(entry) && current_version?(entry) { partner_version(client_agency_id) }
    return nil unless known_keys[:partner_ids].include?(client_agency_id.to_s)

    config = PartnerConfig.find_by(partner_id: client_agency_id)
    unless config && active_in_current_environment?(config)
      @agencies.delete(client_agency_id)
      return nil
    end

    agency = build_agency(config)
    loaded = { loaded_at: now, checked_at: now, version: config.updated_at }
    if agency.nil?
      @agencies[client_agency_id] = loaded.merge(agency: nil, ttl: known_keys_ttl_seconds)
      return nil
    end

    @agencies[client_agency_id] = loaded.merge(agency: agency)
    agency
  end

  # Resolves an agency by its configured subdomain/host slug (e.g. "pa" or
  # "pa.example.com") using the known-keys snapshot, then delegates to #[] for
  # hydration. Unknown domains never reach the database.
  def find_by_domain(domain)
    return nil if domain.blank?

    partner_id = known_keys[:domains][domain.to_s]
    partner_id && self[partner_id]
  end

  def client_agency_ids
    active_partner_configs.pluck(:partner_id)
  end

  def supported_providers_all
    active_partner_configs.map do |config|
      config.supported_providers
    end.flatten.uniq
  end

  # Eagerly validates every active partner config WITHOUT caching them for
  # serving, so a single boot-time pass surfaces misconfiguration early. Logs (but
  # does not raise on) any partner that fails to construct or is missing required
  # configuration, so one bad partner can't take down boot. Run from the
  # validate_partner_configs initializer; serving stays lazy via #[].
  def validate_all
    return unless db_ready?

    active_partner_configs.find_each { |config| validate_config(config) }
  end

  private

  # A cache entry is fresh until it is older than its TTL (the entry's own :ttl
  # if it has one, else the agency cache TTL), after which the next lookup
  # reloads it from the database.
  def fresh?(entry, ttl = entry[:ttl] || cache_ttl_seconds)
    now - entry[:loaded_at] < ttl
  end

  def current_version?(entry)
    return true if now - entry[:checked_at] < VERSION_CHECK_SECONDS
    return false unless yield == entry[:version]

    entry[:checked_at] = now
    true
  end

  # partner_configs.updated_at for one partner; nil once it has been deleted.
  def partner_version(client_agency_id)
    PartnerConfig.where(partner_id: client_agency_id).pick(:updated_at)
  end

  # Changes when any partner is added, removed or edited.
  def known_keys_version
    PartnerConfig.pick(Arel.sql("MAX(updated_at)"), Arel.sql("COUNT(*)"))
  end

  # freeze a snapshot of valid partners so that unknown domains don't do a db query
  def known_keys
    snapshot = @known_keys
    if snapshot && fresh?(snapshot, known_keys_ttl_seconds)
      return snapshot if now - snapshot[:checked_at] < VERSION_CHECK_SECONDS
      return @known_keys = snapshot.merge(checked_at: now).freeze if known_keys_version == snapshot[:version]
    end
    return NO_KNOWN_KEYS unless db_ready?

    version = known_keys_version
    configs = PartnerConfig.select(:partner_id, :domain, :active_demo, :active_prod)
      .select { |config| active_in_current_environment?(config) }

    @known_keys = {
      partner_ids: configs.map(&:partner_id).to_set.freeze,
      domains: configs.filter_map { |c| [ c.domain, c.partner_id ] if c.domain.present? }.to_h.freeze,
      loaded_at: now,
      checked_at: now,
      version: version
    }.freeze
  end

  # Effective cache TTL. In development it is 0 so every lookup reloads from the
  # database and config edits are reflected immediately; elsewhere it is the full
  # CACHE_TTL_SECONDS.
  def cache_ttl_seconds
    Rails.env.development? ? 0 : CACHE_TTL_SECONDS
  end

  # Effective known-keys TTL. Zero in development for the same reason as
  # #cache_ttl_seconds: a partner added locally should be routable on the very
  # next request rather than a minute later.
  def known_keys_ttl_seconds
    Rails.env.development? ? 0 : KNOWN_KEYS_TTL_SECONDS
  end

  # Monotonic clock (seconds) so cache expiry is unaffected by wall-clock changes.
  def now
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  def active_partner_configs
    return PartnerConfig.none unless db_ready?

    if @load_all_agency_configs
      PartnerConfig.all
    elsif demo_mode?
      PartnerConfig.where(active_demo: true)
    elsif Rails.env.production?
      PartnerConfig.where(active_prod: true)
    else
      PartnerConfig.none
    end
  end

  def active_in_current_environment?(config)
    @load_all_agency_configs ||
      (config.active_demo? && demo_mode?) ||
      (config.active_prod? && Rails.env.production?)
  end

  # Builds and validates a single agency for serving. A hard-validation failure
  # is converted to a logged warning + nil rather than a raised exception, so a
  # broken partner config yields a 404 (route won't match) instead of a 500.
  def build_agency(config)
    agency = ClientAgency.new(config)
    warn_on_soft_validation(config, agency)
    agency
  rescue ArgumentError => e
    report_partner_error("Partner #{config.partner_id} failed validation and is unavailable: #{e.message}")
    nil
  end

  # Boot-time counterpart to #build_agency: surfaces both hard and soft problems
  # as log warnings without building anything for serving.
  def validate_config(config)
    agency = ClientAgency.new(config)
    warn_on_soft_validation(config, agency)
  rescue ArgumentError => e
    report_partner_error("Partner #{config.partner_id} failed validation: #{e.message}")
  end

  def warn_on_soft_validation(config, agency)
    if agency.applicant_attributes.empty?
      report_partner_error("Partner #{config.partner_id} has no partner_application_attributes configured. " \
        "API metadata will be silently dropped and data retention will fail.")
    end

    validate_partner_translations(config)
  end

  REQUIRED_TRANSLATION_KEYS = %w[
      shared.agency_full_name
      shared.header.cbv_flow_title
      shared.header.preheader
    ].freeze

  OPTIONAL_TRANSLATION_KEYS = %w[
      shared.agency_acronym
    ].freeze

  def validate_partner_translations(config)
    return unless defined?(::PartnerTranslation) &&
      ActiveRecord::Base.connection.data_source_exists?(:partner_translations)

    partner_id = config.partner_id
    %w[en es].each do |locale|
      REQUIRED_TRANSLATION_KEYS.each do |base_key|
        full_key = "#{base_key}.#{partner_id}"
        has_db = ::PartnerTranslation.exists?(partner_config: config, locale: locale, key: base_key) ||
          ::PartnerTranslation.exists?(partner_config: config, locale: locale, key: full_key)
        has_locale = I18n.exists?(full_key, locale.to_sym)
        next if has_db || has_locale

        default_key = "#{base_key}.default"
        has_db_default = ::PartnerTranslation.exists?(partner_config: config, locale: locale, key: default_key)
        has_locale_default = I18n.exists?(default_key, locale.to_sym)
        next if has_db_default || has_locale_default

        report_partner_warning("Partner #{partner_id} missing translation: #{full_key} (#{locale}) with no default fallback")
      end
    end
  end

  # Guards the lazy DB lookups: the table/column checks tolerate boot-time and
  # rake-task scenarios where the schema isn't ready yet (migrations, db:create).
  def db_ready?
    ActiveRecord::Base.connection.data_source_exists?(:partner_application_attributes) &&
      ActiveRecord::Base.connection.column_exists?(:partner_configs, :partner_identifier_name)
  rescue ActiveRecord::NoDatabaseError, PG::ConnectionBad, ActiveRecord::ConnectionNotEstablished, ActiveRecord::StatementInvalid
    false
  end

  def report_partner_error(message)
    Rails.logger.error(message)
    NewRelic::Agent.notice_error(StandardError.new(message)) if defined?(NewRelic::Agent)
  end

  def report_partner_warning(message)
    Rails.logger.warn(message)
    NewRelic::Agent.notice_error(StandardError.new(message)) if defined?(NewRelic::Agent)
  end

  public

  class ClientAgency
    TransmissionMethodEntry = Struct.new(:method, :configuration, keyword_init: true)

    # One applicant attribute as it is asked for in a particular context.
    AttributeUsage = Struct.new(:name, :required, keyword_init: true) do
      def required?
        !!required
      end
    end

    attr_reader(*%i[
      id
      partner_config_id
      config_version
      agency_name
      timezone
      agency_contact_website
      agency_domain
      authorized_emails
      default_origin
      include_full_ssn
      include_direct_deposit_last_4
      invitation_valid_days
      logo_path
      logo_square_path
      pay_income_days
      pinwheel_api_token
      pinwheel_environment
      argyle_environment
      argyle_enabled
      pinwheel_enabled
      staff_portal_enabled
      sso
      transmission_methods
      weekly_report
      applicant_attributes
      attribute_usages
      generic_links_enabled
      invitation_links_enabled
      report_customization_show_earnings_list
      require_applicant_information_on_invitation
      include_invitation_details_on_weekly_report
      include_paystubs
      encourage_link_sharing
      allow_user_comment
      allow_outside_jobs
      state_name
      partner_identifier_name
      supported_providers
      percent_pinwheel
      percent_argyle
    ])

    def initialize(partner_config)
      raise ArgumentError.new("Failed to initialize ClientAgency with null partner config") unless partner_config.present?

      # TODO: may eventually want to rename @id.
      @id = partner_config.partner_id
      @partner_config_id = partner_config.id
      @config_version = partner_config.updated_at
      @timezone = partner_config.timezone
      @agency_name = partner_config.name
      @agency_contact_website = partner_config.website
      @agency_domain = partner_config.domain
      @default_origin = partner_config.default_origin
      @invitation_valid_days = partner_config.invitation_valid_days_default
      @logo_path = partner_config.logo_path
      @pay_income_days = { w2: partner_config.pay_income_days_w2, gig: partner_config.pay_income_days_gig }
      @argyle_environment = partner_config.argyle_environment || "sandbox"
      @argyle_enabled = partner_config.argyle_enabled
      @pinwheel_enabled = partner_config.pinwheel_enabled
      @supported_providers = partner_config.supported_providers
      @pinwheel_environment = partner_config.pinwheel_environment || "sandbox"

      @transmission_methods = partner_config.partner_transmission_methods.map do |ptm|
        config = ptm.partner_transmission_configs.each_with_object({}) do |txc, h|
          h[txc.key] = txc.value
        end.with_indifferent_access

        TransmissionMethodEntry.new(method: ptm.method_type, configuration: config)
      end

      @transmission_methods.each do |entry|
        method_type = entry.method.to_sym
        next unless TransmissionFilename.file_method?(method_type)
        # remote_directory_for validates that path_prefix is valid for method_type
        TransmissionFilename.remote_directory_for(
          method_type: method_type,
          remote_directory: entry.configuration["path_prefix"]
        )
      rescue ArgumentError => e
        raise ArgumentError.new("Client Agency #{@id}: #{e.message}")
      end

      @staff_portal_enabled = partner_config.staff_portal_enabled
      @weekly_report = {
        "enabled" => partner_config.weekly_report_enabled,
        "recipient" => partner_config.weekly_report_recipients,
        "report_variant" => partner_config.weekly_report_variant
      }

      @applicant_attributes = partner_config.partner_application_attributes.each_with_object({}) do |attr, h|
        h[attr.name] = attr
      end.with_indifferent_access

      # get back the partner attributes necessary for the context, in order as defined.
      @attribute_usages = PartnerAttributeUsage::CONTEXTS.index_with { [] }
      partner_config.partner_attribute_usages.ordered.each do |usage|
        next unless @applicant_attributes.key?(usage.name)
        next unless @attribute_usages.key?(usage.context)

        @attribute_usages[usage.context] << AttributeUsage.new(name: usage.name, required: usage.required)
      end

      @report_customization_show_earnings_list = partner_config.report_customization_show_earnings_list
      @generic_links_enabled = partner_config.generic_links_enabled
      @invitation_links_enabled = partner_config.invitation_links_enabled
      @include_full_ssn = partner_config.include_full_ssn
      @include_direct_deposit_last_4 = partner_config.include_direct_deposit_last_4
      @encourage_link_sharing = partner_config.encourage_link_sharing
      @allow_user_comment = partner_config.allow_user_comment
      @allow_outside_jobs = partner_config.allow_outside_jobs


      @require_applicant_information_on_invitation = @attribute_usages[PartnerAttributeUsage::INVITATION].any?(&:required?)
      @include_invitation_details_on_weekly_report = partner_config.respond_to?(:include_invitation_details_on_weekly_report) &&
        partner_config.include_invitation_details_on_weekly_report
      @include_paystubs = partner_config.respond_to?(:include_paystubs) &&
        partner_config.include_paystubs
      @state_name = partner_config.respond_to?(:state_name) ? partner_config.state_name : nil
      @partner_identifier_name = partner_config.partner_identifier_name
      @percent_pinwheel = partner_config.percent_pinwheel
      @percent_argyle = partner_config.percent_argyle

      raise ArgumentError.new("Client Agency missing id") if @id.blank?
      raise ArgumentError.new("Client Agency #{@id} missing required attribute `timezone`") if @timezone.blank?
      raise ArgumentError.new("Client Agency #{@id} missing required attribute `name`") if @agency_name.blank?
      raise ArgumentError.new("Client Agency #{@id} invalid value for pay_income_days.w2") unless VALID_PAY_INCOME_DAYS.include?(@pay_income_days[:w2])
      raise ArgumentError.new("Client Agency #{@id} invalid value for pay_income_days.gig") unless VALID_PAY_INCOME_DAYS.include?(@pay_income_days[:gig])
      raise ArgumentError.new("Client Agency #{@id} missing required attribute `partner_identifier_name`") if @partner_identifier_name.blank?
      raise ArgumentError.new("Client Agency #{@id} must have at least one transmission method configured") if @transmission_methods.empty?
    end

    def generic_flow_available?
      !!generic_links_enabled
    end

    def invitation_flow_available?
      !!invitation_links_enabled
    end

    # The attributes this partner asks for in `context`, in configured order.
    def attributes_for(context)
      attribute_usages.fetch(context.to_s, [])
    end

    def attribute_names_for(context)
      attributes_for(context).map(&:name)
    end

    def required_attributes_for(context)
      attributes_for(context).select(&:required?).map(&:name)
    end

    def required_for?(context, name)
      required_attributes_for(context).include?(name.to_s)
    end

    # the things that are client-provided info. attributes that are from 'invitation' are not applicant provided
    def applicant_supplied_attribute_names
      attribute_names_for(PartnerAttributeUsage::LANDING_PAGE) |
        attribute_names_for(PartnerAttributeUsage::APPLICANT_INPUT_PAGE)
    end

    # Whether this partner can collect any client-provided information: comments,
    # the other-jobs answer, or attributes the applicant enters themselves. Drives
    # the "client-provided information" footnote on the income report.
    def collects_client_provided_information?
      allow_user_comment || allow_outside_jobs || applicant_supplied_attribute_names.any?
    end

    # goes into useful report validator - these are the itmes that need values before it can submit
    def required_for_submit_attributes
      applicant_attributes.select { |_name, attr| attr.required_for_submit }.keys
    end

    # attributes that can be prefilled from payroll aggregator response model
    def prefillable_attributes
      applicant_attributes.each_with_object({}) do |(name, attr), h|
        h[name] = attr.source_field if attr.source_field.present?
      end
    end

    def validation_regex_for(name)
      applicant_attributes[name]&.validation_regex.presence
    end

    # Returns true if this agency has the given transmission method configured.
    def has_transmission_method?(method_type)
      @transmission_methods.any? { |tm| tm.method == method_type.to_s }
    end

    # Returns the configuration hash for a specific transmission method type.
    def transmission_configuration_for(method_type)
      entry = @transmission_methods.find { |tm| tm.method == method_type.to_s }
      entry&.configuration || {}.with_indifferent_access
    end

    def self.case_number(cbv_flow)
      cbv_flow.cbv_applicant.case_number.rjust(8, "0")
    end

    def format_timestamp(time)
      return nil if time.nil?

      time.in_time_zone(timezone).strftime("%m/%d/%Y %H:%M:%S")
    end
  end
end
