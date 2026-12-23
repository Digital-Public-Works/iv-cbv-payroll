require "rails_helper"
require Rails.root.join("config/puma_cloudwatch_metrics")

RSpec.describe PumaCloudWatchMetrics do
  describe ".utilization" do
    it "is busy threads as a percentage of max threads in single mode" do
      expect(described_class.utilization({ busy_threads: 2, max_threads: 5 })).to eq(40.0)
    end

    it "goes over 100 when requests are queued for a thread" do
      expect(described_class.utilization({ busy_threads: 8, max_threads: 5 })).to eq(160.0)
    end

    it "combines every worker in cluster mode" do
      stats = {
        worker_status: [
          { last_status: { busy_threads: 5, max_threads: 5 } },
          { last_status: { busy_threads: 0, max_threads: 5 } }
        ]
      }
      expect(described_class.utilization(stats)).to eq(50.0)
    end

    it "accepts string keys" do
      expect(described_class.utilization({ "busy_threads" => 1, "max_threads" => 4 })).to eq(25.0)
    end

    it "is nil before the server reports a thread pool" do
      expect(described_class.utilization({})).to be_nil
      expect(described_class.utilization({ worker_status: [ { last_status: {} } ] })).to be_nil
    end
  end

  describe ".counted_request?" do
    it "counts application work, whatever the response" do
      expect(described_class.counted_request?({ controller: "Cbv::SynchronizationsController", status: 200 })).to be(true)
      expect(described_class.counted_request?({ controller: "Api::InvitationsController", status: 422 })).to be(true)
      expect(described_class.counted_request?({ controller: "Cbv::EntriesController", status: nil })).to be(true)
    end

    it "leaves out health checks, CSP reports and not-found pages" do
      expect(described_class.counted_request?({ controller: "HealthCheckController", status: 200 })).to be(false)
      expect(described_class.counted_request?({ controller: "CspReportsController", status: 204 })).to be(false)
      expect(described_class.counted_request?({ controller: "PagesController", status: 404 })).to be(false)
    end
  end

  describe ".count_requests" do
    let(:counter) { PumaCloudWatchMetrics::Counter.new }
    let!(:subscriber) { described_class.count_requests(counter) }

    after { ActiveSupport::Notifications.unsubscribe(subscriber) }

    it "counts finished controller actions that do application work" do
      ActiveSupport::Notifications.instrument("process_action.action_controller", controller: "Cbv::EntriesController", status: 200)
      ActiveSupport::Notifications.instrument("process_action.action_controller", controller: "HealthCheckController", status: 200)
      ActiveSupport::Notifications.instrument("process_action.action_controller", controller: "PagesController", status: 404)

      expect(counter.take).to eq(1)
    end
  end

  describe PumaCloudWatchMetrics::Counter do
    it "hands back the count so far and starts again from zero" do
      counter = described_class.new
      3.times { counter.increment }

      expect(counter.take).to eq(3)
      expect(counter.take).to eq(0)
    end

    it "keeps every increment from concurrent threads" do
      counter = described_class.new
      Array.new(8) { Thread.new { 250.times { counter.increment } } }.each(&:join)

      expect(counter.take).to eq(2000)
    end
  end

  describe "sampling and publishing" do
    let(:client) { Aws::CloudWatch::Client.new(stub_responses: true) }
    let(:logger) { instance_double(Logger, warn: nil) }
    let(:busy) { [ 0 ] }
    let(:counter) { PumaCloudWatchMetrics::Counter.new }
    let(:publisher) do
      described_class.new(
        service_name: "app-test",
        client: client,
        stats: -> { { busy_threads: busy.first, max_threads: 5 } },
        request_counter: counter,
        logger: logger
      )
    end

    def put_requests
      client.api_requests.select { |r| r[:operation_name] == :put_metric_data }
    end

    it "publishes nothing until a full minute of samples is collected" do
      (described_class::SAMPLES_PER_PUBLISH - 1).times { publisher.tick }
      expect(put_requests).to be_empty
    end

    it "publishes the minute's samples as one statistic set and starts over" do
      samples = [ 0, 5 ] + [ 1 ] * (described_class::SAMPLES_PER_PUBLISH - 2)
      samples.each do |value|
        busy[0] = value
        publisher.tick
      end

      expect(put_requests.size).to eq(1)
      params = put_requests.first[:params]
      expect(params[:namespace]).to eq("VMI/Puma")

      datum = params[:metric_data].first
      expect(datum).to include(
        metric_name: "ThreadUtilization",
        dimensions: [ { name: "ServiceName", value: "app-test" } ],
        unit: "Percent"
      )
      expect(datum[:statistic_values]).to eq(
        sample_count: described_class::SAMPLES_PER_PUBLISH.to_f,
        sum: samples.sum * 20.0,
        minimum: 0.0,
        maximum: 100.0
      )
      expect(publisher.samples).to be_empty
    end

    it "publishes the minute's application requests as a per-minute rate" do
      requests_per_tick = [ 0, 4 ] + [ 1 ] * (described_class::SAMPLES_PER_PUBLISH - 2)
      requests_per_tick.each do |count|
        count.times { counter.increment }
        publisher.tick
      end

      datum = put_requests.first[:params][:metric_data].find { |d| d[:metric_name] == "ApplicationRequests" }
      expect(datum).to include(dimensions: [ { name: "ServiceName", value: "app-test" } ], unit: "Count")

      stats = datum[:statistic_values]
      # CloudWatch's Average (sum / sample count) is the requests in the minute.
      expect(stats[:sum] / stats[:sample_count]).to eq(requests_per_tick.sum)
      expect(stats).to include(minimum: 0.0, maximum: 48.0)
      expect(publisher.request_samples).to be_empty
    end

    it "still publishes requests while Puma has no thread pool to report" do
      quiet = described_class.new(service_name: "app-test", client: client, stats: -> { {} }, request_counter: counter, logger: logger)
      described_class::SAMPLES_PER_PUBLISH.times { quiet.tick }

      names = put_requests.first[:params][:metric_data].map { |d| d[:metric_name] }
      expect(names).to eq([ "ApplicationRequests" ])
    end

    it "logs and drops the minute when publishing fails, without raising" do
      client.stub_responses(:put_metric_data, "AccessDenied")

      expect {
        described_class::SAMPLES_PER_PUBLISH.times { publisher.tick }
      }.not_to raise_error
      expect(logger).to have_received(:warn).with(/PumaCloudWatchMetrics: .*AccessDenied/)
      expect(publisher.samples).to be_empty
    end

    it "logs and carries on when the stats can't be read" do
      failing = described_class.new(service_name: "app-test", client: client, stats: -> { raise "no stats" }, logger: logger)

      expect { failing.tick }.not_to raise_error
      expect(logger).to have_received(:warn).with(/no stats/)
    end
  end
end
