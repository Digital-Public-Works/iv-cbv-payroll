class ApplicationController < ActionController::Base
  include NonProductionAccessible

  helper :view
  helper_method :current_agency, :show_menu?
  around_action :switch_locale
  around_action :add_newrelic_partner_metadata
  before_action :add_newrelic_metadata
  before_action :redirect_if_maintenance_mode
  before_action :enable_mini_profiler_in_demo
  before_action :set_device_id_cookie

  rescue_from ActionController::InvalidAuthenticityToken do
    redirect_to root_url, flash: { slim_alert: { type: "info", message_html:  t("cbv.error_missing_token_html") } }
  end

  def after_sign_in_path_for(user)
    caseworker_dashboard_path(client_agency_id: user.client_agency_id)
  end

  def after_sign_out_path_for(resource_or_scope)
    new_user_session_path(client_agency_id: params[:client_agency_id])
  end

  def switch_locale(&action)
    requested_locale = params[:locale]
    locale = CbvFlowInvitation::VALID_LOCALES.include?(requested_locale) ? requested_locale : I18n.default_locale
    I18n.with_locale(locale, &action)
  end

  def agency_config
    ClientAgencyConfig.instance
  end

  private

  def set_device_id_cookie
    cookies.permanent.signed[:device_id] ||= {
      value: SecureRandom.uuid,
      httponly: true
    }
  end

  def show_menu?
    # show the menu if we're in the cbv flow
    return true if controller_path.start_with?("cbv/")
    user_signed_in? && !home_page?
  end

  def home_page?
    request.path == root_path
  end

  def current_agency
    # First try to get the agency from the client_agency_id parameter
    return @current_agency if @current_agency.present?

    if params[:client_agency_id].present?
      @current_agency = agency_config[params[:client_agency_id]]
      return @current_agency if @current_agency.present?
    end

    # If not found from params, try to detect from domain
    client_agency_id_from_domain = detect_client_agency_from_domain
    if client_agency_id_from_domain.present?
      @current_agency = agency_config[client_agency_id_from_domain]
    end

    @current_agency
  end

  def enable_mini_profiler_in_demo
    return unless is_not_production?

    Rack::MiniProfiler.authorize_request
  end

  def detect_client_agency_from_domain
    return nil unless request.host.present?

    host = request.host
    subdomain = host.split(".").first

    agency = agency_config.find_by_domain(subdomain) || agency_config.find_by_domain(host)
    agency&.id
  end

  protected

  def pinwheel_for(cbv_flow)
    environment = agency_config[cbv_flow.client_agency_id].pinwheel_environment

    Aggregators::Sdk::PinwheelService.new(environment)
  end

  def argyle_for(cbv_flow)
    environment = agency_config[cbv_flow.client_agency_id].argyle_environment
    Aggregators::Sdk::ArgyleService.new(environment)
  end

  def add_newrelic_metadata
    attributes = {
      cbv_flow_id: session[:cbv_flow_id],
      device_id: cookies.permanent.signed[:device_id],
      session_id: session.id.to_s,
      client_agency_id: params[:client_agency_id],
      locale: params[:locale],
      user_id: current_user.try(:id)
    }

    NewRelic::Agent.add_custom_attributes(attributes)
  end

  # tag newrelic data with partner id so we know which partner the error came from
  def add_newrelic_partner_metadata
    yield
  ensure
    begin
      NewRelic::Agent.add_custom_attributes({
        client_agency_id: newrelic_client_agency_id,
        cbv_flow_id: @cbv_flow.try(:id)
      }.compact)
    rescue => ex
      # Never let tagging replace the original error.
      Rails.logger.warn("Unable to add New Relic partner metadata: #{ex.class} #{ex.message}")
    end
  end

  def newrelic_client_agency_id
    @cbv_flow.try(:client_agency_id).presence ||
      current_user.try(:client_agency_id).presence ||
      params[:client_agency_id].presence ||
      detect_client_agency_from_domain
  end

  def event_logger
    @event_logger ||= GenericEventTracker.new
  end

  def redirect_if_maintenance_mode
    if ENV["MAINTENANCE_MODE"] == "true"
      redirect_to maintenance_path
    end
  end
end
