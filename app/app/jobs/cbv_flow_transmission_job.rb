# Per-method transmission worker. CaseWorkerTransmitterJob orchestrates which
# methods need to run for a given CbvFlow and enqueues one of these jobs per
# method (sftp, webhook, shared_email, etc.); this job delivers a single method
# and records the outcome on its CbvFlowTransmission row. Shoryuken handles
# retries on failure.
class CbvFlowTransmissionJob < ApplicationJob
  include Cbv::AggregatorDataHelper

  queue_as { self.class.queue_with_suffix(:report_sender) }

  def perform(cbv_flow_transmission_id)
    transmission = CbvFlowTransmission.find_by(id: cbv_flow_transmission_id)
    raise "CbvFlowTransmission #{cbv_flow_transmission_id} not found" unless transmission
    return if transmission.succeeded?

    cbv_flow = transmission.cbv_flow
    tag_newrelic_partner(
      cbv_flow.client_agency_id,
      cbv_flow_id: cbv_flow.id,
      cbv_flow_transmission_id: transmission.id,
      transmission_method: transmission.method_type
    )
    current_agency = agency_config[cbv_flow.client_agency_id]
    raise "Client agency #{cbv_flow.client_agency_id} not found for CbvFlow #{cbv_flow.id}" unless current_agency

    # TODO: refactor AggregatorDataHelper to accept cbv_flow as a parameter
    # instead of relying on the @cbv_flow instance variable side-effect.
    @cbv_flow = cbv_flow
    aggregator_report = set_aggregator_report

    begin
      Transmitters::TransmissionMethodTypes.transmitter_class(transmission.method_type)
        .new(cbv_flow, current_agency, aggregator_report, transmission.configuration)
        .deliver
    rescue => e
      transmission.update!(status: :failed, last_error: e.message)
      raise
    end

    record_success!(transmission, cbv_flow, current_agency)
  end

  def agency_config
    ClientAgencyConfig.instance
  end

  private

  # record_success! includes the business logic on how to handle the first and subsequent
  # successful transmission to a partner. (e.g. a report may get sent over shared email
  # before it transmits over sftp)
  def record_success!(transmission, cbv_flow, current_agency)
    now = Time.current
    first_success = false

    # update the corresponding db fields as a transaction.
    ActiveRecord::Base.transaction do
      transmission.update!(status: :succeeded, succeeded_at: now, last_error: nil)
      first_success = first_transmission_success?(cbv_flow, now)
    end

    if transmission.webhook?
      track_webhook_event_triggered(cbv_flow, transmission)
    else
      track_report_delivery_event(cbv_flow, transmission)
    end

    enqueue_transmission_complete_webhook_job(current_agency, transmission)

    return unless first_success

    # only for the first successful transmission, enqueue the agency name matching job
    enqueue_agency_name_matching_job(cbv_flow)
  end

  # Stamps cbv_flow.transmitted_at on the first successful delivery. Later
  # successes return false without overwriting.
  def first_transmission_success?(cbv_flow, now)
    return false if cbv_flow.transmitted_at.present?

    cbv_flow.with_lock do
      return false if cbv_flow.reload.transmitted_at.present?
      cbv_flow.update!(transmitted_at: now)
    end
    true
  end

  def enqueue_transmission_complete_webhook_job(current_agency, transmission)
    # The webhook transmission is the ReportSubmission itself; it transfers no
    # report files, so there is nothing to send a completion notice for.
    return if transmission.webhook?

    return unless Transmitters::WebhookTransmitter.events_contract_config(current_agency)

    TransmissionCompleteWebhookJob.perform_later(transmission.id)
  end

  def enqueue_agency_name_matching_job(cbv_flow)
    return unless cbv_flow.cbv_applicant.agency_expected_names.any?

    MatchAgencyNamesJob.perform_later(cbv_flow.id)
  end

  # track event on delivery
  def track_report_delivery_event(cbv_flow, transmission)
    event_logger.track(TrackEvent::ReportDelivery, nil, transmission_event_attributes(cbv_flow, transmission))
  end

  # Track event on webhook send
  def track_webhook_event_triggered(cbv_flow, transmission)
    event_logger.track(TrackEvent::WebhookEventTriggered, nil,
      transmission_event_attributes(cbv_flow, transmission).merge(
        Transmitters::WebhookTransmitter.tracking_attributes(
          transmission.configuration, Transmitters::WebhookTransmitter::REPORT_SUBMISSION
        )
      ))
  end

  def transmission_event_attributes(cbv_flow, transmission)
    {
      time: Time.current.to_i,
      client_agency_id: cbv_flow.client_agency_id,
      cbv_applicant_id: cbv_flow.cbv_applicant_id,
      cbv_flow_id: cbv_flow.id,
      cbv_flow_transmission_id: transmission.id,
      transmission_method: transmission.method_type,
      seconds_since_shared: cbv_flow.consented_to_authorized_use_at &&
        (Time.current - cbv_flow.consented_to_authorized_use_at).to_i,
      device_id: cbv_flow.device_id,
      invitation_id: cbv_flow.cbv_flow_invitation_id
    }
  end
end
