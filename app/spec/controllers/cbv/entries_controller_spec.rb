require "rails_helper"

RSpec.describe Cbv::EntriesController do
  describe "#show" do
    render_views

    it "redirects the user back to the homepage with timeout parameter" do
      expect { get :show }
        .not_to change { session[:cbv_flow_id] }
      expect(response).to redirect_to(root_url(cbv_flow_timeout: true))
    end

    context "when following a link from a flow invitation" do
      let(:seconds_since_invitation) { 300 }
      let(:invitation) do
        create(
          :cbv_flow_invitation,
          created_at: seconds_since_invitation.seconds.ago,
          cbv_applicant_attributes: {
            case_number: "ABC1234"
          }
        )
      end

      around do |ex|
        Timecop.freeze(&ex)
      end

      it "renders properly" do
        get :show, params: { token: invitation.auth_token }

        expect(response).to be_successful
      end

      context "when the invitation was auto-created by a generic link" do
        let(:invitation) { create(:cbv_flow_invitation, :auto_created) }

        it "starts a flow while the partner still offers the generic flow" do
          expect { get :show, params: { token: invitation.auth_token } }
            .to change(CbvFlow, :count).by(1)
        end

        it "stops working once the partner turns generic links off" do
          stub_client_agency_config_value("sandbox", "generic_links_enabled", false)

          expect { get :show, params: { token: invitation.auth_token } }
            .not_to change(CbvFlow, :count)
          expect(response).to redirect_to(root_url)
        end
      end

      it "leaves a caseworker invitation working regardless of the generic-link setting" do
        stub_client_agency_config_value("sandbox", "generic_links_enabled", false)

        expect { get :show, params: { token: invitation.auth_token } }
          .to change(CbvFlow, :count).by(1)
      end

      it "stops a caseworker invitation once the partner turns the invitation flow off" do
        stub_client_agency_config_value("sandbox", "invitation_links_enabled", false)

        expect { get :show, params: { token: invitation.auth_token } }
          .not_to change(CbvFlow, :count)
        expect(response).to redirect_to(root_url)
      end

      it "leaves an auto-created invitation working regardless of the invitation-link setting" do
        stub_client_agency_config_value("sandbox", "invitation_links_enabled", false)
        auto = create(:cbv_flow_invitation, :auto_created)

        expect { get :show, params: { token: auto.auth_token } }
          .to change(CbvFlow, :count).by(1)
      end

      context "when the partner collects something at the landing page" do
        let(:invitation) { create(:cbv_flow_invitation, :auto_created) }

        before do
          config = PartnerConfig.find_by(partner_id: "sandbox")
          PartnerAttributeUsage.create!(
            partner_config: config,
            context: PartnerAttributeUsage::LANDING_PAGE,
            name: "case_number",
            required: true
          )
          ClientAgencyConfig.reset!
        end

        it "sends a generic flow to the landing page before the consent page" do
          session[:cbv_generic_entry] = true

          get :show, params: { token: invitation.auth_token }

          expect(response).to redirect_to(cbv_flow_landing_page_path)
        end

        it "takes an invitation flow straight to consent" do
          get :show, params: { token: invitation.auth_token }

          expect(response).to be_successful
        end

        it "stops redirecting once the landing page has been passed" do
          session[:cbv_generic_entry] = true
          get :show, params: { token: invitation.auth_token }
          CbvFlow.last.complete_landing_page_step!

          get :show

          expect(response).to be_successful
        end
      end

      it "does not mark the flow generic" do
        get :show, params: { token: invitation.auth_token }

        expect(invitation.cbv_flows.first).not_to be_generic
      end

      context "when the generic link sent the applicant here" do
        it "marks the flow generic" do
          session[:cbv_generic_entry] = true

          get :show, params: { token: invitation.auth_token }

          expect(invitation.cbv_flows.first).to be_generic
        end

        it "clears the marker so a later invitation link is not also marked generic" do
          session[:cbv_generic_entry] = true

          get :show, params: { token: invitation.auth_token }

          expect(session[:cbv_generic_entry]).to be_nil
        end
      end

      it "sets a CbvFlow object based on the invitation" do
        expect { get :show, params: { token: invitation.auth_token } }
          .to change { session[:cbv_flow_id] }
                .from(nil)
                .to(be_an(Integer))

        cbv_flow = invitation.cbv_flows.first
        expect(cbv_flow).to have_attributes(
          cbv_applicant: have_attributes(client_agency_id: "sandbox", case_number: "ABC1234"),
          cbv_flow_invitation: invitation
        )
      end

      it "successfully starts the flow with a 10-character token" do
        expect(invitation.auth_token.length).to eq(10)

        get :show, params: { token: invitation.auth_token }
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Review pay from your job")
      end

      it "successfully starts the flow with a 36-character legacy token" do
        legacy_uuid = SecureRandom.alphanumeric(36)
        invitation.update_column(:auth_token, legacy_uuid)

        expect(invitation.reload.auth_token).to eq(legacy_uuid)
        expect(invitation.auth_token.length).to eq(36)

        get :show, params: { token: invitation.auth_token }
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Review pay from your job")
      end

      it "mentions sharing a link with household members" do
        get :show, params: { token: invitation.auth_token }
        expect(response.body).to include(I18n.t("cbv.entries.show.step3_description_link_sharing"))
      end

      it "mentions adding comments to the report" do
        get :show, params: { token: invitation.auth_token }
        expect(response.body).to include("You can check the details and add comments to the report")
      end

      context "when the agency does not allow user comments" do
        before do
          stub_client_agency_config_value("sandbox", "allow_user_comment", false)
        end

        it "does not mention adding comments to the report" do
          get :show, params: { token: invitation.auth_token }
          expect(response.body).to include("You can check the details of the report")
          expect(response.body).not_to include("add comments")
        end
      end

      context "when the agency does not encourage link sharing" do
        before do
          stub_client_agency_config_value("sandbox", "encourage_link_sharing", false)
        end

        it "does not mention sharing a link with household members" do
          get :show, params: { token: invitation.auth_token }
          expect(response.body).not_to include(I18n.t("cbv.entries.show.step3_description_link_sharing"))
        end
      end

      context "with multiple cbv flows" do
        it "sends multiple related tracking events" do
          expect(MixpanelEventTrackingJob).to receive(:perform_later).with("ApplicantClickedCBVInvitationLink", anything, hash_including(
            cbv_flow_id: be_a(Integer),
            time: be_a(Integer),
            invitation_id: invitation.id,
            client_agency_id: invitation.client_agency_id,
            seconds_since_invitation: seconds_since_invitation
          ))

          expect(MixpanelEventTrackingJob).to receive(:perform_later).with("CbvPageView", anything, hash_including(
            user_agent: be_a(String),
            invitation_id: invitation.id,
            cbv_flow_id: be_a(Integer),
            client_agency_id: invitation.client_agency_id,
            path: a_string_starting_with("/start/")
          ))

          expect(MixpanelEventTrackingJob).to receive(:perform_later).with("ApplicantViewedAgreement", anything, hash_including(
            cbv_flow_id: be_a(Integer),
            time: be_a(Integer),
            invitation_id: invitation.id,
            client_agency_id: invitation.client_agency_id
          ))

          get :show, params: { token: invitation.auth_token }
        end
      end


      it "sends events with metadata" do
        request.headers["User-Agent"] = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

        expect(MixpanelEventTrackingJob).to receive(:perform_later).with("ApplicantClickedCBVInvitationLink", anything, hash_including(
          cbv_flow_id: be_a(Integer),
          time: be_a(Integer),
          invitation_id: invitation.id,
          client_agency_id: invitation.client_agency_id,
          seconds_since_invitation: seconds_since_invitation
        ))

        expect(MixpanelEventTrackingJob).to receive(:perform_later).with("CbvPageView", anything, hash_including(
          user_agent: be_a(String),
          invitation_id: invitation.id,
          cbv_flow_id: be_a(Integer),
          client_agency_id: invitation.client_agency_id,
          path: a_string_starting_with("/start/")
        ))

        expect(MixpanelEventTrackingJob).to receive(:perform_later).with("ApplicantViewedAgreement", anything, hash_including(
          cbv_flow_id: be_a(Integer),
          time: be_a(Integer),
          invitation_id: invitation.id,
          client_agency_id: invitation.client_agency_id
        ))

        get :show, params: { token: invitation.auth_token }
      end

      it "tracks a CbvPageView event with Mixpanel (from the base controller)" do
        expect(MixpanelEventTrackingJob).to receive(:perform_later).with("CbvPageView", anything, hash_including(
          invitation_id: invitation.id,
          cbv_flow_id: be_a(Integer),
          client_agency_id: invitation.client_agency_id,
          path: a_string_starting_with("/start/")
        ))

        allow(MixpanelEventTrackingJob).to receive(:perform_later).with("ApplicantClickedCBVInvitationLink", anything, anything)
        allow(MixpanelEventTrackingJob).to receive(:perform_later).with("ApplicantViewedAgreement", anything, anything)

        request.headers["User-Agent"] = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
        get :show, params: { token: invitation.auth_token }
      end

      it "includes origin information in ApplicantViewedAgreement event when set" do
        session[:cbv_origin] = "mail"

        allow(MixpanelEventTrackingJob).to receive(:perform_later)
        expect(MixpanelEventTrackingJob).to receive(:perform_later).with("ApplicantViewedAgreement", anything, hash_including(
          origin: "mail"
        ))

        get :show, params: { token: invitation.auth_token }
      end

      it "includes origin information in ApplicantAgreed event when agreeing" do
        session[:cbv_origin] = "sms"

        allow(MixpanelEventTrackingJob).to receive(:perform_later)
        expect(MixpanelEventTrackingJob).to receive(:perform_later).with("ApplicantAgreed", anything, hash_including(
          origin: "sms"
        ))

        post :create, params: { token: invitation.auth_token, agreement: "1" }
      end

      context "when returning to an already-visited flow invitation" do
        let!(:existing_cbv_flow) { create(:cbv_flow, :invited, cbv_flow_invitation: invitation) }

        it "creates a new CbvFlow object" do
          get :show, params: { token: invitation.auth_token }

          expect(session[:cbv_flow_id]).not_to eq(existing_cbv_flow.id)
        end

        context "when the CbvFlow was already completed" do
          before do
            existing_cbv_flow.update(confirmation_code: "FOOBAR")
          end

          let!(:connected_account) do
            create(:payroll_account,
              cbv_flow: existing_cbv_flow,
              aggregator_account_id: SecureRandom.uuid,
              created_at: 4.minutes.ago
            )
          end

          it "creates a new CbvFlow object" do
            expect { get :show, params: { token: invitation.auth_token } }
              .to change { session[:cbv_flow_id] }
                .from(nil)
                .to(be_an(Integer))
              .and change(CbvFlow, :count).by(1)

            expect(assigns(:cbv_flow)).to be_present
            expect(assigns(:cbv_flow).cbv_flow_invitation).to eq(invitation)
          end
        end
      end

      context "when there is a CbvFlow from a different invitation in the session" do
        let(:other_invitation) { create(:cbv_flow_invitation) }
        let(:other_cbv_flow) { create(:cbv_flow, :invited, cbv_flow_invitation: other_invitation) }

        before do
          session[:cbv_flow_id] = other_cbv_flow.id
        end

        it "replaces the session's CbvFlow id with the one from the link token" do
          expect { get :show, params: { token: invitation.auth_token } }
            .to change { session[:cbv_flow_id] }
                  .from(other_cbv_flow.id)
                  .to(be_an(Integer))
        end
      end

      context "when the token is invalid" do
        it "redirects to the homepage" do
          expect { get :show, params: { token: "some-invalid-token" } }
            .not_to change { session[:cbv_flow_id] }

          expect(response).to redirect_to(root_url)
        end
      end

      context "when the invitation is expired" do
        before do
          allow_any_instance_of(CbvFlowInvitation)
            .to receive(:expired?)
            .and_return(true)
        end

        it "redirects to the expired invitations page" do
          expect { get :show, params: { token: invitation.auth_token } }
            .not_to change { session[:cbv_flow_id] }

          expect(response).to redirect_to(cbv_flow_expired_invitation_path(client_agency_id: invitation.client_agency_id))
        end
      end
    end

    context "when the session points to a deleted cbv flow" do
      before do
        session[:cbv_flow_id] = -1
      end

      it "redirects to the homepage with timeout parameter" do
        get :show

        expect(response).to redirect_to(root_url(cbv_flow_timeout: true))
      end
    end
  end

  describe 'invitation flow limit' do
    let(:user) { create(:user) }
    let(:cbv_applicant) { create(:cbv_applicant, client_agency_id: 'sandbox') }
    let(:invitation) do
      create(:cbv_flow_invitation,
             user: user,
             cbv_applicant: cbv_applicant,
             client_agency_id: 'sandbox'
      )
    end

    before do
      allow(CbvFlowInvitation).to receive(:find_by).with(auth_token: invitation.auth_token).and_return(invitation)
      allow(NewRelic::EventLogger).to receive(:track)
    end

    context 'when invitation has not reached limit' do
      before do
        create_list(:cbv_flow, 99, cbv_flow_invitation: invitation, cbv_applicant: cbv_applicant)
      end

      it 'allows access' do
        get :show, params: { token: invitation.auth_token }
        expect(response).not_to redirect_to(root_url)
      end

      it 'does not record NewRelic event' do
        get :show, params: { token: invitation.auth_token }
        expect(NewRelic::EventLogger).not_to have_received(:track).with("InvitationLimitReached", anything)
      end
    end

    context 'when invitation has reached limit' do
      before do
        create_list(:cbv_flow, 100, cbv_flow_invitation: invitation, cbv_applicant: cbv_applicant)
      end

      it 'redirects to root with alert' do
        get :show, params: { token: invitation.auth_token }

        expect(response).to redirect_to(root_url)
        expect(flash[:alert]).to eq(I18n.t('cbv.error_invitation_limit_reached'))
      end

      it 'records NewRelic custom event with correct attributes' do
        get :show, params: { token: invitation.auth_token }

        expect(NewRelic::EventLogger).to have_received(:track).with(
          "InvitationLimitReached",
          {
            invitation_id: invitation.id,
            client_agency_id: invitation.client_agency_id,
            cbv_flow_count: 100
          }
        )
      end

      # From the request to what New Relic receives: the controller supplies the partner
      # and invitation, and the API client adds the environment to every event.
      it 'sends New Relic the environment, the partner and the invitation id' do
        allow(NewRelic::EventLogger).to receive(:track).and_call_original
        stub_request(:post, %r{insights-collector\.newrelic\.com/v1/accounts/.+/events}).to_return(status: 200, body: "{}")

        perform_enqueued_jobs(only: NewRelicEventTrackingJob) do
          get :show, params: { token: invitation.auth_token }
        end

        sent = WebMock::RequestRegistry.instance.requested_signatures.hash.keys
          .select { |request| request.uri.host == "insights-collector.newrelic.com" }
          .map { |request| JSON.parse(Zlib.gunzip(request.body)).first }
          .find { |event| event["eventType"] == "InvitationLimitReached" }

        expect(sent).to include(
          "invitation_id" => invitation.id,
          "client_agency_id" => "sandbox",
          "cbv_flow_count" => 100,
          "env" => NewRelic::EventAttributes.env,
          "appName" => NewRelic::EventAttributes.app_name
        )
        expect(sent["env"]).to be_present
        expect(sent["appName"]).to be_present
      end

      it 'logs warning message' do
        expect(Rails.logger).to receive(:warn).with("Invitation #{invitation.id} reached flow limit")

        get :show, params: { token: invitation.auth_token }
      end
    end

    context 'when invitation has exceeded limit' do
      before do
        create_list(:cbv_flow, 105, cbv_flow_invitation: invitation, cbv_applicant: cbv_applicant)
      end

      it 'redirects to root with alert' do
        get :show, params: { token: invitation.auth_token }

        expect(response).to redirect_to(root_url)
        expect(flash[:alert]).to eq(I18n.t('cbv.error_invitation_limit_reached'))
      end

      it 'records NewRelic custom event with actual count' do
        get :show, params: { token: invitation.auth_token }

        expect(NewRelic::EventLogger).to have_received(:track).with(
          "InvitationLimitReached",
          {
            invitation_id: invitation.id,
            client_agency_id: invitation.client_agency_id,
            cbv_flow_count: 105
          }
        )
      end
    end

    context 'when multiple requests hit the limit' do
      before do
        create_list(:cbv_flow, 100, cbv_flow_invitation: invitation, cbv_applicant: cbv_applicant)
      end

      it 'records NewRelic event for each request' do
        get :show, params: { token: invitation.auth_token }
        get :show, params: { token: invitation.auth_token }

        expect(NewRelic::EventLogger).to have_received(:track).with(
          "InvitationLimitReached",
          anything
        ).twice
      end
    end
  end
end
