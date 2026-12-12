class CaseWorkerTransmitterJob < ApplicationJob
  queue_as { self.class.queue_with_suffix(:report_sender) }

  def perform(cbv_flow_id)
    cbv_flow = CbvFlow.find(cbv_flow_id)
    tag_newrelic_partner(cbv_flow.client_agency_id, cbv_flow_id: cbv_flow.id)
    current_agency = current_agency(cbv_flow)
    raise "Client agency #{cbv_flow.client_agency_id} not found for CbvFlow #{cbv_flow.id}" unless current_agency

    transmissions = synchronize_transmissions!(cbv_flow, current_agency)

    transmissions.each do |transmission|
      next if transmission.succeeded?
      CbvFlowTransmissionJob.perform_later(transmission.id)
    end
  end

  private

  def synchronize_transmissions!(cbv_flow, current_agency)
    configured_methods = current_agency.transmission_methods.index_by { |entry| entry.method.to_s }

    configured_methods.map do |method_type, entry|
      transmission = cbv_flow.cbv_flow_transmissions.find_or_initialize_by(method_type: method_type)
      # guard against config changing; once it is transmitted the path that was used should not change
      transmission.configuration = entry.configuration unless transmission.succeeded?
      transmission.status = :pending if transmission.failed?
      transmission.save!
      transmission
    end
  end

  def current_agency(cbv_flow)
    ClientAgencyConfig.instance[cbv_flow.client_agency_id]
  end
end
