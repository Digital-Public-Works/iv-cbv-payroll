require_relative "../concerns/queueable"

class ApplicationJob < ActiveJob::Base
  include Queueable

  # If transmission succeeeded but the partner rejected the payload, do not retry, and raise the error
  class NonRetryableError < StandardError; end

  retry_on Exception, wait: :polynomially_longer, attempts: 3

  def event_logger
    @event_logger ||= GenericEventTracker.new
  end

  # tag NR with partner data, plus any extra non-PII context (e.g. which
  # transmission failed). The same attributes go on the QueueJobFailed event.
  def tag_newrelic_partner(client_agency_id, cbv_flow_id: nil, **extra_attributes)
    @newrelic_attributes = { client_agency_id: client_agency_id, cbv_flow_id: cbv_flow_id, **extra_attributes }.compact
    NewRelic::Agent.add_custom_attributes(@newrelic_attributes)
  rescue => ex
    # Never let tagging fail the job.
    Rails.logger.warn("Unable to add New Relic partner metadata: #{ex.class} #{ex.message}")
  end

  # Uses https://edgeguides.rubyonrails.org/active_job_basics.html#error-reporting-on-jobs as a pattern
  # in order to send information to newrelic that we had a failed job and enable alerting on said failed job.
  rescue_from(Exception) do |error|
    NewRelic::Agent.record_custom_event(TrackEvent::QueueJobFailed, {
      job_class: (self.class.name || "UnknownJob"),
      queue_name: (self.queue_name || "default"),
      failed_at: Time.current.to_s,
      error_class: error.class.name,
      error_message: error.message,
      retryable: !error.is_a?(NonRetryableError),
      **NewRelic::EventAttributes.agent_environment
    }.merge(@newrelic_attributes || {}))
    raise error unless error.is_a?(NonRetryableError)
  end
end
