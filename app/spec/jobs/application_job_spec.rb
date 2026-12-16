require "rails_helper"

RSpec.describe ApplicationJob do
  class TestJob < ApplicationJob
    def perform
      raise "failed"
    end
  end

  class NonRetryableTestJob < ApplicationJob
    def perform
      raise ApplicationJob::NonRetryableError, "rejected"
    end
  end

  class PartnerTaggedTestJob < ApplicationJob
    def perform
      tag_newrelic_partner("sandbox", cbv_flow_id: 123)
      raise "failed"
    end
  end

  describe "#tag_newrelic_partner" do
    before do
      allow(NewRelic::Agent).to receive(:add_custom_attributes)
      allow(NewRelic::Agent).to receive(:record_custom_event)
    end

    it "adds the partner and flow to the job's New Relic transaction" do
      expect { PartnerTaggedTestJob.perform_now }.to raise_error("failed")

      expect(NewRelic::Agent).to have_received(:add_custom_attributes).with({ client_agency_id: "sandbox", cbv_flow_id: 123 })
    end

    it "includes the partner and flow on the QueueJobFailed event" do
      expect { PartnerTaggedTestJob.perform_now }.to raise_error("failed")

      expect(NewRelic::Agent).to have_received(:record_custom_event)
        .with("QueueJobFailed", hash_including(client_agency_id: "sandbox", cbv_flow_id: 123))
    end

    it "includes the environment on the QueueJobFailed event" do
      expect { PartnerTaggedTestJob.perform_now }.to raise_error("failed")

      expect(NewRelic::Agent).to have_received(:record_custom_event)
        .with("QueueJobFailed", hash_including(env: NewRelic::EventAttributes.env))
    end

    it "adds extra attributes to both the transaction and the QueueJobFailed event" do
      job_class = Class.new(ApplicationJob) do
        def self.name = "ExtraAttributesTestJob"

        def perform
          tag_newrelic_partner("sandbox", transmission_method: "sftp")
          raise "failed"
        end
      end

      expect { job_class.perform_now }.to raise_error("failed")

      expect(NewRelic::Agent).to have_received(:add_custom_attributes)
        .with({ client_agency_id: "sandbox", transmission_method: "sftp" })
      expect(NewRelic::Agent).to have_received(:record_custom_event)
        .with("QueueJobFailed", hash_including(client_agency_id: "sandbox", transmission_method: "sftp"))
    end

    it "leaves the partner off the QueueJobFailed event when the job never tagged one" do
      expect { TestJob.perform_now }.to raise_error("failed")

      expect(NewRelic::Agent).to have_received(:record_custom_event)
        .with("QueueJobFailed", hash_excluding(:client_agency_id))
    end

    it "doesn't fail the job if tagging fails" do
      allow(NewRelic::Agent).to receive(:add_custom_attributes).and_raise("tagging failed")

      expect { PartnerTaggedTestJob.perform_now }.to raise_error("failed")
    end
  end

  it "records to newrelic" do
    expect(NewRelic::Agent).to receive(:record_custom_event).with("QueueJobFailed", hash_including(retryable: true))
    expect { TestJob.perform_now }.to raise_error("failed")
  end

  context "when the job raises a NonRetryableError" do
    it "records to newrelic and doesn't re-raise, so the message isn't redelivered" do
      expect(NewRelic::Agent).to receive(:record_custom_event)
        .with("QueueJobFailed", hash_including(error_class: "ApplicationJob::NonRetryableError", error_message: "rejected", retryable: false))
      expect { NonRetryableTestJob.perform_now }.not_to raise_error
    end
  end
end
