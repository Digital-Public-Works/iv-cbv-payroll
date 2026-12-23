# frozen_string_literal: true

require "logger"

# Publishes two per-task web metrics to CloudWatch for autoscaling, once a
# minute from samples taken every few seconds:
#
# - ThreadUtilization: busy Puma threads plus queued requests, as a percentage
#   of max threads. Over 100 means requests are waiting for a thread.
# - ApplicationRequests: requests per minute that did application work. Health
#   checks, CSP reports and 404s are left out, and so is anything Rails answers
#   before a controller (static files, blocked hosts, routing redirects), so a
#   scanner or a misbehaving browser can't make it look like real traffic.
class PumaCloudWatchMetrics
  NAMESPACE = "VMI/Puma"
  METRIC_NAME = "ThreadUtilization"
  REQUESTS_METRIC_NAME = "ApplicationRequests"
  SAMPLE_INTERVAL = 5
  SAMPLES_PER_PUBLISH = 12
  UNCOUNTED_CONTROLLERS = %w[HealthCheckController CspReportsController].freeze

  # Requests counted since the last sample; shared by every request thread.
  class Counter
    def initialize
      @mutex = Mutex.new
      @count = 0
    end

    def increment
      @mutex.synchronize { @count += 1 }
    end

    # The count so far, starting again from zero.
    def take
      @mutex.synchronize do
        count = @count
        @count = 0
        count
      end
    end
  end

  def self.request_counter
    @request_counter ||= Counter.new
  end

  def self.start(service_name:)
    require "aws-sdk-cloudwatch"

    count_requests(request_counter)

    publisher = new(service_name: service_name, client: Aws::CloudWatch::Client.new, stats: -> { Puma.stats_hash }, request_counter: request_counter)
    Thread.new do
      Thread.current.name = "puma cloudwatch metrics"
      publisher.run
    end
  end

  # Counts every finished controller action that counted_request? accepts.
  # Returns the subscriber.
  def self.count_requests(counter)
    ActiveSupport::Notifications.subscribe("process_action.action_controller") do |event|
      counter.increment if counted_request?(event.payload)
    end
  end

  # Whether a finished controller action counts towards ApplicationRequests.
  def self.counted_request?(payload)
    return false if UNCOUNTED_CONTROLLERS.include?(payload[:controller])

    payload[:status] != 404
  end

  # Busy threads over max threads, as a percentage, across every Puma worker in
  # cluster mode. Nil until the server has a thread pool to report.
  def self.utilization(stats)
    servers = stat(stats, :worker_status)&.map { |worker| stat(worker, :last_status) || {} } || [ stats ]
    max_threads = servers.sum { |server| stat(server, :max_threads).to_i }
    return nil if max_threads.zero?

    busy_threads = servers.sum { |server| stat(server, :busy_threads).to_i }
    busy_threads * 100.0 / max_threads
  end

  def self.stat(hash, key)
    hash[key] || hash[key.to_s]
  end
  private_class_method :stat

  attr_reader :samples, :request_samples

  def initialize(service_name:, client:, stats:, request_counter: Counter.new, logger: default_logger)
    @service_name = service_name
    @client = client
    @stats = stats
    @request_counter = request_counter
    @logger = logger
    reset
  end

  def run
    loop do
      sleep SAMPLE_INTERVAL
      tick
    end
  end

  def tick
    @ticks += 1
    # Each sample is that interval's requests as a per-minute rate, so the
    # minute's average is the requests in the minute.
    @request_samples << @request_counter.take * (60.0 / SAMPLE_INTERVAL)
    value = self.class.utilization(@stats.call)
    @samples << value if value
    flush if @ticks >= SAMPLES_PER_PUBLISH
  rescue => e
    reset
    @logger.warn("PumaCloudWatchMetrics: #{e.class}: #{e.message}")
  end

  def flush
    utilization = @samples
    requests = @request_samples
    reset

    metric_data = [ datum(REQUESTS_METRIC_NAME, "Count", requests) ]
    metric_data.unshift(datum(METRIC_NAME, "Percent", utilization)) if utilization.any?

    @client.put_metric_data(namespace: NAMESPACE, metric_data: metric_data)
  end

  private

  def reset
    @ticks = 0
    @samples = []
    @request_samples = []
  end

  def datum(name, unit, values)
    {
      metric_name: name,
      dimensions: [ { name: "ServiceName", value: @service_name } ],
      timestamp: Time.now,
      unit: unit,
      statistic_values: {
        sample_count: values.size.to_f,
        sum: values.sum,
        minimum: values.min,
        maximum: values.max
      }
    }
  end

  def default_logger
    defined?(Rails) && Rails.logger ? Rails.logger : Logger.new($stderr)
  end
end
