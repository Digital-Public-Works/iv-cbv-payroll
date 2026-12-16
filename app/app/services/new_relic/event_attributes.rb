module NewRelic
  module EventAttributes
    module_function

    # get appname in case it doesn't already have it
    def environment
      { appName: app_name, env: env }
    end

    # For events recorded through the agent, which already adds appName.
    def agent_environment
      { env: env }
    end

    def app_name
      Array(NewRelic::Agent.config[:app_name]).first.presence || "DiCIT VMI (#{Rails.env})"
    end

    def env
      ENV["DOMAIN_NAME"].presence || Rails.env
    end
  end
end
