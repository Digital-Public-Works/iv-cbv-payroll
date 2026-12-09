Rails.application.config.after_initialize do
  Rails.application.config.webhooks_initialization_error = nil

  # Only run this when running the Rails server in development
  if Rails.env.development? && defined?(::Rails::Server)
    begin
      # NGROK_API_URL points at an ngrok container when running in Docker
      ngrok_api_url = ENV.fetch("NGROK_API_URL", "http://127.0.0.1:4040")
      tunnels_json = Net::HTTP.get(URI("#{ngrok_api_url}/api/tunnels"))
      tunnels = JSON.parse(tunnels_json)["tunnels"]
      tunnel_url = tunnels.first["public_url"]
      Rails.logger.info "Found ngrok tunnel at #{tunnel_url}!"

      subscription_name = ENV["USER"]
      raise "USER environment variable not specified" unless subscription_name.present?


      all_supported_providers = ClientAgencyConfig.instance.supported_providers_all

      if all_supported_providers.include?(:pinwheel)
        # Pinwheel webhooks setup
        pinwheel_webhooks = PinwheelWebhookManager.new
        pinwheel_webhooks.create_subscription_if_necessary(tunnel_url, subscription_name)
      end

      if all_supported_providers.include?(:argyle)
        partner_ids = PartnerConfig.order(:id).select { |c| (c.argyle_environment.presence || "sandbox") == "sandbox" }.map(&:partner_id)
        agency_id = partner_ids.include?("sandbox") ? "sandbox" : partner_ids.first

        if agency_id
          argyle_webhooks = ArgyleWebhooksManager.new(agency_id: agency_id, logger: ActiveSupport::Logger.new(STDOUT))
          argyle_webhooks.create_subscriptions_if_necessary(tunnel_url, subscription_name)
        else
          Rails.logger.warn "No partner uses the Argyle sandbox environment; skipping Argyle webhook registration"
        end
      end
    rescue => ex
      Rails.application.config.webhooks_initialization_error = ex.message
      Rails.logger.error "🟥 Unable to configure webhooks for development: #{ex}"
      Rails.logger.error "🟥   in #{ex.backtrace.first}"
      Rails.logger.error ex.inspect
    end
  end
end
