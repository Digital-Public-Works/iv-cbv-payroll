require "rails_helper"
require Rails.root.join("config/puma_cloudwatch_metrics")

# The counter sees real requests through the Rails stack: application pages
# count, and traffic answered before or outside the application does not.
RSpec.describe "Counting application requests for autoscaling", type: :request do
  let(:counter) { PumaCloudWatchMetrics::Counter.new }
  let!(:subscriber) { PumaCloudWatchMetrics.count_requests(counter) }

  before { CspReportsController::RATE_LIMIT_STORE.clear }
  after { ActiveSupport::Notifications.unsubscribe(subscriber) }

  it "counts an application page" do
    get root_path
    expect(counter.take).to eq(1)
  end

  it "does not count health checks, CSP reports or unknown pages" do
    get "/health"
    post "/csp-reports", params: { "csp-report" => { "violated-directive" => "img-src" } }.to_json, headers: { "CONTENT_TYPE" => "application/csp-report" }
    get "/this-page-does-not-exist"

    expect(counter.take).to eq(0)
  end
end
