require "rails_helper"

RSpec.describe NewRelic::EventAttributes do
  describe ".app_name" do
    it "is the agent's app name for this environment" do
      allow(NewRelic::Agent.config).to receive(:[]).and_call_original
      allow(NewRelic::Agent.config).to receive(:[]).with(:app_name).and_return([ "DiCIT VMI (Production)" ])

      expect(described_class.app_name).to eq("DiCIT VMI (Production)")
    end

    it "is never blank, even without an agent app name" do
      allow(NewRelic::Agent.config).to receive(:[]).and_call_original
      allow(NewRelic::Agent.config).to receive(:[]).with(:app_name).and_return(nil)

      expect(described_class.app_name).to eq("DiCIT VMI (test)")
    end
  end

  describe ".env" do
    it "is the domain the environment serves" do
      stub_environment_variable("DOMAIN_NAME", "demo.divt.app") do
        expect(described_class.env).to eq("demo.divt.app")
      end
    end

    it "falls back to the Rails environment, so it is never blank" do
      stub_environment_variable("DOMAIN_NAME", "") do
        expect(described_class.env).to eq("test")
      end
    end
  end

  it "gives Event API events both appName and env, and agent events env" do
    expect(described_class.environment.keys).to contain_exactly(:appName, :env)
    expect(described_class.agent_environment.keys).to contain_exactly(:env)
  end
end
