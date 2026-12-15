require 'rails_helper'

RSpec.describe ApplicationController, type: :controller do
  controller do
    skip_around_action :switch_locale
    def test_action
      switch_locale do
        render plain: I18n.locale.to_s
      end
    end

    def show
      @agency = current_agency
      render plain: @agency.id
    end
  end

  describe '#switch_locale' do
    before do
      I18n.default_locale = :en
      routes.draw do
        get 'test_action', to: 'anonymous#test_action'
      end
    end

    it 'uses the locale from params if it is valid' do
      get :test_action, params: { locale: 'es' }
      expect(response.body).to eq('es')
    end

    it 'uses the default locale if the param locale is not valid' do
      get :test_action, params: { locale: 'de' }
      expect(response.body).to eq('en')
    end

    it 'uses the default locale if no locale param is provided' do
      get :test_action
      expect(response.body).to eq('en')
    end
  end

  describe '#enable_mini_profiler_in_demo' do
    before do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("DOMAIN_NAME").and_return(domain_name)
      routes.draw do
        get 'test_action', to: 'anonymous#test_action'
      end
    end

    context 'when in demo environment' do
      let(:domain_name) { "demo.divt.app" }

      it 'authorizes mini profiler' do
        expect(Rack::MiniProfiler).to receive(:authorize_request)
        get :test_action
      end
    end

    context 'when not in demo environment' do
      let(:domain_name) { "snap-income-pilot.com" }

      it 'does not authorize mini profiler' do
        allow(Rails.env).to receive_messages(development?: false, test?: false, production?: true)

        expect(Rack::MiniProfiler).not_to receive(:authorize_request)
        get :test_action
      end
    end
  end

  describe '#detect_client_agency_from_domain' do
    before do
      routes.draw do
        get 'show', to: 'anonymous#show'
      end
      stub_client_agency_config_value("sandbox", "agency_domain", "sandbox.verifymyincome.org")
    end

    it "identifies the correct agency config based on the domain name" do
      request.host = "sandbox.verifymyincome.org"
      get :show
      expect(response.body).to eq("sandbox")
    end

    it "returns nil when domain does not match a configured client agency" do
      request.host = "unknown.example.org"
      result = controller.send(:detect_client_agency_from_domain)
      expect(result).to be_nil
    end
  end

  describe '#add_newrelic_partner_metadata' do
    controller do
      def flow_action
        @cbv_flow = CbvFlow.find(params[:cbv_flow_id])
        render plain: "ok"
      end

      def failing_flow_action
        @cbv_flow = CbvFlow.find(params[:cbv_flow_id])
        raise "boom"
      end

      def plain_action
        render plain: "ok"
      end
    end

    let(:cbv_flow) { create(:cbv_flow, client_agency_id: "sandbox") }

    before do
      routes.draw do
        get 'flow_action', to: 'anonymous#flow_action'
        get 'failing_flow_action', to: 'anonymous#failing_flow_action'
        get 'plain_action', to: 'anonymous#plain_action'
      end
      allow(NewRelic::Agent).to receive(:add_custom_attributes)
    end

    it "tags the transaction with the flow's partner and id" do
      get :flow_action, params: { cbv_flow_id: cbv_flow.id }

      expect(NewRelic::Agent).to have_received(:add_custom_attributes)
        .with({ client_agency_id: "sandbox", cbv_flow_id: cbv_flow.id })
    end

    it "still tags the transaction when the action raises" do
      expect { get :failing_flow_action, params: { cbv_flow_id: cbv_flow.id } }.to raise_error("boom")

      expect(NewRelic::Agent).to have_received(:add_custom_attributes)
        .with({ client_agency_id: "sandbox", cbv_flow_id: cbv_flow.id })
    end

    it "prefers the signed-in user's partner over a client_agency_id param" do
      user = create(:user, client_agency_id: "sandbox")
      sign_in user

      get :plain_action, params: { client_agency_id: "some_other_partner" }

      expect(NewRelic::Agent).to have_received(:add_custom_attributes).with({ client_agency_id: "sandbox" })
    end

    it "falls back to the partner from the domain when there is no flow" do
      stub_client_agency_config_value("sandbox", "agency_domain", "sandbox.verifymyincome.org")
      request.host = "sandbox.verifymyincome.org"

      get :plain_action

      expect(NewRelic::Agent).to have_received(:add_custom_attributes).with({ client_agency_id: "sandbox" })
    end

    it "does not replace the original error if tagging fails" do
      allow(NewRelic::Agent).to receive(:add_custom_attributes)
        .with({ client_agency_id: "sandbox", cbv_flow_id: cbv_flow.id })
        .and_raise("tagging failed")

      expect { get :failing_flow_action, params: { cbv_flow_id: cbv_flow.id } }.to raise_error("boom")
    end
  end
end
