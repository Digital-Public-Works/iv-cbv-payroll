# Work around Capybara 3.40.0's Chrome session reset failing on Chrome 158+.

require "capybara/selenium/driver"

module CapybaraChromeResetOriginFix
  private

  def execute_cdp(cmd, params = {})
    return super unless cmd == "Storage.clearDataForOrigin" && params[:origin] == "*"

    super("Network.clearBrowserCookies")

    other_types = params[:storageTypes].to_s.split(",") - [ "cookies" ]
    server_url = Capybara.current_session.server&.base_url
    return if other_types.empty? || server_url.nil?

    super(cmd, origin: server_url, storageTypes: other_types.join(","))
  end
end

if Gem::Version.new(Capybara::VERSION) <= Gem::Version.new("3.40.0")
  Capybara::Selenium::Driver::ChromeDriver.prepend(CapybaraChromeResetOriginFix)
end
