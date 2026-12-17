# Sends a TransmissionComplete webhook event after one non-webhook transmission
# method (sftp, s3, shared_email, etc.) has delivered successfully for
# a CbvFlow. CbvFlowTransmissionJob enqueues one of these per successful method,
# only when the partner config has a webhook transmission method on the events
# contract (contract_version "2"; legacy webhook consumers only accept
# ReportSubmission).
class TransmissionCompleteWebhookJob < ApplicationJob
  queue_as { self.class.queue_with_suffix(:report_sender) }

  def perform(cbv_flow_transmission_id)
    transmission = CbvFlowTransmission.find_by(id: cbv_flow_transmission_id)
    raise "CbvFlowTransmission #{cbv_flow_transmission_id} not found" unless transmission

    cbv_flow = transmission.cbv_flow
    # This job sends the webhook *about* another (completed) transmission, so its
    # details are labelled "completed_" to avoid reading as the one that failed.
    tag_newrelic_partner(
      cbv_flow.client_agency_id,
      cbv_flow_id: cbv_flow.id,
      completed_cbv_flow_transmission_id: transmission.id,
      completed_transmission_method: transmission.method_type
    )
    current_agency = agency_config[cbv_flow.client_agency_id]
    raise "Client agency #{cbv_flow.client_agency_id} not found for CbvFlow #{cbv_flow.id}" unless current_agency

    # Re-checked here because the partner config can change while this job is
    # queued (e.g. rolled back to contract 1); it also supplies the URL and key.
    webhook_config = Transmitters::WebhookTransmitter.events_contract_config(current_agency)
    return unless webhook_config

    result = Transmitters::WebhookTransmitter.post_event(
      webhook_config,
      event_type: Transmitters::WebhookTransmitter::TRANSMISSION_COMPLETE,
      confirmation_code: cbv_flow.confirmation_code,
      payload: {
        confirmation_code: cbv_flow.confirmation_code,
        transmission_method: transmission.method_type,
        uri: asset_uri(transmission, cbv_flow, current_agency),
        completed_at: transmission.succeeded_at.utc.iso8601
      }
    )

    # only track this if the post was successful and the receiver accepted it
    track_webhook_event_triggered(cbv_flow, transmission, webhook_config)

    result
  end

  def agency_config
    ClientAgencyConfig.instance
  end

  private

  def track_webhook_event_triggered(cbv_flow, transmission, webhook_config)
    event_logger.track(TrackEvent::WebhookEventTriggered, nil, {
      time: Time.current.to_i,
      client_agency_id: cbv_flow.client_agency_id,
      cbv_applicant_id: cbv_flow.cbv_applicant_id,
      cbv_flow_id: cbv_flow.id,
      completed_cbv_flow_transmission_id: transmission.id,
      seconds_since_shared: cbv_flow.consented_to_authorized_use_at &&
        (Time.current - cbv_flow.consented_to_authorized_use_at).to_i,
      device_id: cbv_flow.device_id,
      invitation_id: cbv_flow.cbv_flow_invitation_id
    }.merge(
      Transmitters::WebhookTransmitter.tracking_attributes(
        webhook_config, Transmitters::WebhookTransmitter::TRANSMISSION_COMPLETE
      )
    ))
  end

  # Must match ReportSubmission's report_metadata.filenames[method]; keep in
  # step with CbvFlowToJson#build_filenames.
  def asset_uri(transmission, cbv_flow, current_agency)
    method_type = transmission.method_type.to_sym
    return nil unless TransmissionFilename.file_method?(method_type)

    TransmissionFilename.full_path(
      cbv_flow: cbv_flow,
      agency: current_agency,
      method_type: method_type,
      remote_directory: TransmissionFilename.remote_directory_from_config(
        method_type: method_type,
        configuration: transmission.configuration
      ),
      encrypted: TransmissionFilename.encrypted?(method_type: method_type, configuration: transmission.configuration)
    )
  end
end
