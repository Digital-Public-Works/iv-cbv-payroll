require "rails_helper"

# Events recorded through the New Relic agent get appName from the agent; they
# also carry env, and the partner where there is one.
RSpec.describe "New Relic agent events", type: :model do
  before { allow(NewRelic::Agent).to receive(:record_custom_event) }

  it "AdminApiAction carries the environment and the partner" do
    AdminApi::ActionLog.record(action: "update", actor: "op@example.org", partner_id: "sandbox", result: "ok", changed: %w[name])

    expect(NewRelic::Agent).to have_received(:record_custom_event)
      .with("AdminApiAction", hash_including(env: NewRelic::EventAttributes.env, partner: "sandbox", client_agency_id: "sandbox"))
  end

  it "DataRetentionRun carries the environment" do
    DataRetentionService.new.redact_all!

    expect(NewRelic::Agent).to have_received(:record_custom_event)
      .with(DataRetentionService::RUN_EVENT, hash_including(env: NewRelic::EventAttributes.env))
  end
end
