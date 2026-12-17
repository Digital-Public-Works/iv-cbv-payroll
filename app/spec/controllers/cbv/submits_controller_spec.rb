require "rails_helper"

RSpec.describe Cbv::SubmitsController do
  include PinwheelApiHelper
  include ArgyleApiHelper
  include_context "gpg_setup"

  let(:current_time) { Date.parse('2024-06-18') }
  let(:mock_client_agency) { instance_double(ClientAgencyConfig::ClientAgency) }
  let(:sandbox_user) { create(:user, email: "test@test.com", client_agency_id: 'sandbox') }


  around do |ex|
    Timecop.freeze(&ex)
  end

  describe "#show" do
    # context "when using pinwheel" do
    #   let(:supported_jobs) { %w[income paystubs employment identity] }
    #   let(:errored_jobs) { [] }
    #   let(:cbv_applicant) { create(:cbv_applicant, created_at: current_time, case_number: "ABC1234") }
    #   let(:pinwheel_report) { build(:pinwheel_report, :with_pinwheel_account) }

    #   let(:cbv_flow) do
    #     create(:cbv_flow,
    #            :invited,
    #            :with_pinwheel_account,
    #            :completed,
    #            with_errored_jobs: errored_jobs,
    #            created_at: current_time,
    #            supported_jobs: supported_jobs,
    #            cbv_applicant: cbv_applicant
    #     )
    #   end

    #   before do
    #     cbv_applicant.update(snap_application_date: current_time)
    #     cbv_flow.payroll_accounts.first.update(aggregator_account_id: "03e29160-f7e7-4a28-b2d8-813640e030d3")

    #     session[:cbv_flow_id] = cbv_flow.id
    #     pinwheel_stub_request_end_user_accounts_response
    #     pinwheel_stub_request_end_user_paystubs_response
    #     pinwheel_stub_request_employment_info_response unless errored_jobs.include?("employment")
    #     pinwheel_stub_request_income_metadata_response if supported_jobs.include?("income")
    #     pinwheel_stub_request_identity_response
    #     allow(Aggregators::AggregatorReports::PinwheelReport).to receive(:new).and_return(pinwheel_report)
    #   end

    #   context "when rendering views" do
    #     render_views

    #     context "with incomplete cbv_flow" do
    #       let(:cbv_flow) do
    #         create(:cbv_flow,
    #                :invited,
    #                :with_pinwheel_account,
    #                with_errored_jobs: errored_jobs,
    #                created_at: current_time,
    #                supported_jobs: supported_jobs,
    #                cbv_applicant: cbv_applicant
    #         )
    #       end

    #       it "renders properly" do
    #         get :show
    #         expect(controller.send(:has_consent)).to be_falsey
    #         expect(response.body).to include("Legal agreement")
    #         expect(response).to be_successful
    #       end
    #     end

    #     it "renders pdf properly" do
    #       get :show, format: :pdf
    #       expect(response).to be_successful
    #       expect(response.header['Content-Type']).to include 'pdf'
    #     end

    #     context "when only paystubs are supported" do
    #       let(:supported_jobs) { %w[paystubs] }

    #       it "renders pdf properly" do
    #         get :show, format: :pdf
    #         expect(response).to be_successful
    #         expect(response.header['Content-Type']).to include 'pdf'
    #       end
    #     end

    #     context "when a supported job errors" do
    #       let(:supported_jobs) { %w[income paystubs employment] }
    #       let(:errored_jobs) { [ "employment" ] }

    #       it "renders pdf properly" do
    #         get :show, format: :pdf
    #         expect(response).to be_successful
    #         expect(response.header['Content-Type']).to include 'pdf'
    #       end
    #     end

    #     context "when multiple accounts, one errored one good" do
    #       let(:supported_jobs) { %w[income paystubs employment] }
    #       let(:errored_jobs) { [ "employment" ] }

    #       it "renders a pdf" do
    #         create(:payroll_account, :pinwheel_fully_synced, cbv_flow: cbv_flow, aggregator_account_id: "account1")
    #         expect(response).to be_successful
    #       end
    #     end

    #     context "when rendering for a az des caseworker" do
    #       it "shows the right client information fields" do
    #         cbv_flow.update!(client_agency_id: "az_des")
    #         cbv_flow.cbv_applicant.update!(case_number: "12345")
    #         get :show, format: :pdf, params: {
    #          is_caseworker: "true"
    #        }

    #         pdf_text = extract_pdf_text(response)

    #         expect(pdf_text).to include("Case number")
    #         expect(pdf_text).to include("00012345")
    #         expect(pdf_text).not_to include(I18n.t("cbv.submits.show.application_or_recertification_date"))
    #       end
    #     end

    #     context "when rendering for a pa dhs caseworker" do
    #       it "shows the right client information fields" do
    #         cbv_flow.update!(client_agency_id: "pa_dhs")
    #         cbv_flow.cbv_applicant.update!(case_number: "12345")
    #         get :show, format: :pdf, params: {
    #           is_caseworker: "true"
    #         }

    #         pdf_text = extract_pdf_text(response)

    #         expect(pdf_text).not_to include(I18n.t("cbv.submits.show.application_or_recertification_date"))
    #       end
    #     end


    #     context "with sandbox client agency" do
    #       context "when rendering for a caseworker" do
    #         it "shows the right client information fields" do
    #           get :show, format: :pdf, params: {
    #               is_caseworker: "true"
    #             }

    #           pdf_text = extract_pdf_text(response)

    #           expect(pdf_text).to include(I18n.t("cbv.applicant_informations.sandbox.fields.first_name.prompt"))
    #           expect(pdf_text).to include(I18n.t("cbv.applicant_informations.sandbox.fields.middle_name.prompt"))
    #           expect(pdf_text).to include(I18n.t("cbv.applicant_informations.sandbox.fields.last_name.prompt"))
    #           expect(pdf_text).to include(I18n.t("cbv.applicant_informations.sandbox.fields.case_number.prompt"))
    #           expect(pdf_text).to include(I18n.t("cbv.submits.show.pdf.caseworker.ssn"))
    #           expect(pdf_text).to include(I18n.t("cbv.submits.show.application_or_recertification_date"))
    #         end
    #       end

    #       context "when rendering for a client" do
    #         it "does not show the client information fields" do
    #           get :show, format: :pdf

    #           pdf_text = extract_pdf_text(response)

    #           expect(pdf_text).to include(I18n.t("cbv.applicant_informations.sandbox.fields.first_name.prompt"))
    #           expect(pdf_text).to include(I18n.t("cbv.applicant_informations.sandbox.fields.middle_name.prompt"))
    #           expect(pdf_text).to include(I18n.t("cbv.applicant_informations.sandbox.fields.last_name.prompt"))
    #           expect(pdf_text).to include(I18n.t("cbv.applicant_informations.sandbox.fields.case_number.prompt"))
    #           expect(pdf_text).not_to include(I18n.t("cbv.submits.show.pdf.caseworker.ssn"))
    #         end
    #       end
    #     end
    #   end

    #   context "when legal agreement checked" do
    #     before do
    #       cbv_flow.update(consented_to_authorized_use_at: Time.now)
    #     end

    #     it "hides legal agreement if already checked" do
    #       get :show

    #       expect(response.body).not_to include("Legal Agreement")
    #     end
    #   end

    #   context "for a completed CbvFlow" do
    #     before do
    #       cbv_flow.update(confirmation_code: "ABC123")
    #     end

    #     it "allows the user to download the PDF summary" do
    #       get :show, format: :pdf
    #       expect(response).to be_successful
    #       expect(response.header['Content-Type']).to include 'pdf'
    #     end

    #     it "redirects the user to the success page if the user goes back to the page" do
    #       get :show
    #       expect(response).to redirect_to(cbv_flow_success_path)
    #     end
    #   end

    #   it "renders pdf properly" do
    #     get :show, format: :pdf
    #     expect(response).to be_successful
    #     expect(response.header['Content-Type']).to include 'pdf'
    #   end

    #   context "when only paystubs are supported" do
    #     let(:supported_jobs) { %w[paystubs] }

    #     it "renders pdf properly" do
    #       get :show, format: :pdf
    #       expect(response).to be_successful
    #       expect(response.header['Content-Type']).to include 'pdf'
    #     end
    #   end
    # end
    context "when using argyle" do
      context "for Bob (a gig worker)" do
        let(:cbv_applicant) { create(:cbv_applicant, created_at: current_time, case_number: "ABC1234") }
        let(:account_id) { "019571bc-2f60-3955-d972-dbadfe0913a8" }
        let(:supported_jobs) { %w[accounts identity paystubs employment] }
        let(:errored_jobs) { [] }
        let(:cbv_flow) do
          create(:cbv_flow,
                 :completed,
                 :invited,
                 created_at: current_time,
                 cbv_applicant: cbv_applicant
          )
        end
        let!(:payroll_account) do
          create(
            :payroll_account,
            :argyle_fully_synced,
            with_errored_jobs: errored_jobs,
            cbv_flow: cbv_flow,
            aggregator_account_id: account_id,
            supported_jobs: supported_jobs,
            )
        end

        before do
          session[:cbv_flow_id] = cbv_flow.id
          argyle_stub_request_identities_response("bob")
          argyle_stub_request_paystubs_response("bob")
          argyle_stub_request_gigs_response("bob")
          argyle_stub_request_account_response("bob")
        end

        render_views

        it "renders properly" do
          get :show, format: :pdf
          pdf_text = extract_pdf_text(response)

          expect(response).to be_successful
          expect(pdf_text).not_to include("Pay Date")
          expect(pdf_text).not_to include("Gross pay YTD")
          expect(pdf_text).not_to include("Pay period")
          expect(pdf_text).not_to include("Payments after taxes and deductions (net)")
          expect(pdf_text).not_to include("Deduction")
          expect(pdf_text).not_to include("Base Pay")
        end

        # name is in custom_attributes, not on a database column
        it "shows the applicant's name and case number in the client information" do
          get :show, format: :pdf
          pdf_text = extract_pdf_text(response)

          expect(pdf_text).to include("Jane")
          expect(pdf_text).to include("Sue")
          expect(pdf_text).to include("Doe")
          expect(pdf_text).to include("ABC1234")
        end

        it "shows the payroll account name on the applicant's PDF but not the SSN" do
          get :show, format: :pdf
          pdf_text = extract_pdf_text(response)

          expect(pdf_text).to include("Client full name (linked to payroll account)")
          expect(pdf_text).to include("Bob Jones")
          expect(pdf_text).not_to include("XXX-XX-")
        end

        it "shows the payroll account name and SSN on the caseworker PDF" do
          get :show, format: :pdf, params: { is_caseworker: "true" }
          pdf_text = extract_pdf_text(response)

          expect(pdf_text).to include("Client full name (linked to payroll account)")
          expect(pdf_text).to include("Bob Jones")
          expect(pdf_text).to include("XXX-XX-")
        end

        describe "client-provided footnote marker" do
          let(:labels) { [] }

          before do
            allow(controller).to receive(:render_to_string).and_wrap_original do |original, *args, **kwargs|
              html = original.call(*args, **kwargs)
              labels.concat(Nokogiri::HTML(html).css("th, td").map { |cell| cell.inner_html.strip })
              html
            end
          end

          it "marks values the applicant entered" do
            cbv_applicant.record_attribute_provenance([ :first_name ])
            cbv_applicant.save!

            get :show, format: :pdf

            expect(labels).to include("First name<sup>1</sup>")
          end

          it "does not mark values prefilled from the payroll provider" do
            cbv_applicant.record_attribute_provenance([ :first_name ], source: CbvApplicant::PAYROLL_PROVIDER_SOURCE)
            cbv_applicant.save!

            get :show, format: :pdf

            expect(labels).to include("First name")
            expect(labels).not_to include("First name<sup>1</sup>")
          end
        end

        it "asks about other jobs and explains the client-provided footnote" do
          get :show, format: :pdf
          pdf_text = extract_pdf_text(response)

          expect(pdf_text).to include("Does the client have additional jobs they will verify separately?")
          expect(pdf_text).to include(I18n.t("cbv.submits.show.pdf.caseworker.client_provided_information"))
        end

        context "when the partner does not ask about outside jobs" do
          before do
            stub_client_agency_config_value("sandbox", "allow_outside_jobs", false)
          end

          it "leaves out the other jobs row but keeps the rest of the client information" do
            get :show, format: :pdf
            pdf_text = extract_pdf_text(response)

            expect(pdf_text).not_to include("additional jobs they will verify separately")
            expect(pdf_text).to include(I18n.t("cbv.submits.show.pdf.shared.client_information"))
          end
        end

        context "when the partner collects no client-provided information" do
          before do
            stub_client_agency_config_value("sandbox", "allow_outside_jobs", false)
            stub_client_agency_config_value("sandbox", "allow_user_comment", false)
            stub_client_agency_config_value("sandbox", "applicant_supplied_attribute_names", [])
          end

          it "leaves out the empty client information table and the footnote" do
            get :show, format: :pdf
            pdf_text = extract_pdf_text(response)

            expect(pdf_text).not_to include(I18n.t("cbv.submits.show.pdf.shared.client_information"))
            expect(pdf_text).not_to include(I18n.t("cbv.submits.show.pdf.caseworker.client_provided_information"))
            expect(pdf_text).to include(I18n.t("cbv.submits.show.pdf.shared.report_details"))
          end

          # The table is hidden by whether it has rows, not by the partner's
          # settings, so the caseworker's partner identifier still shows.
          context "when the caseworker report has a partner identifier" do
            before do
              allow(ClientAgency::ReportFields).to receive(:caseworker_specific_fields)
                .and_return([ [ ".pdf.caseworker.case_number", "ABC1234" ] ])
            end

            it "keeps the client information table for the caseworker" do
              get :show, format: :pdf, params: { is_caseworker: "true" }
              pdf_text = extract_pdf_text(response)

              expect(pdf_text).to include(I18n.t("cbv.submits.show.pdf.shared.client_information"))
              expect(pdf_text).to include("ABC1234")
              expect(pdf_text).not_to include(I18n.t("cbv.submits.show.pdf.caseworker.client_provided_information"))
            end
          end
        end

        context "when the client has added a comment" do
          let(:cbv_flow) do
            create(:cbv_flow,
                   :completed,
                   :invited,
                   created_at: current_time,
                   cbv_applicant: cbv_applicant,
                   additional_information: { account_id => { "comment" => "My hours vary seasonally" } }
            )
          end

          it "renders the client comment block" do
            get :show, format: :pdf
            pdf_text = extract_pdf_text(response)

            expect(pdf_text).to include("Client Comments")
            expect(pdf_text).to include("My hours vary seasonally")
          end

          context "when the partner does not allow user comments" do
            before { stub_client_agency_config_value("sandbox", "allow_user_comment", false) }

            it "does not render the client comment block" do
              get :show, format: :pdf
              pdf_text = extract_pdf_text(response)

              expect(pdf_text).not_to include("Client Comments")
              expect(pdf_text).not_to include("My hours vary seasonally")
            end
          end
        end

        context "when the client has not added a comment" do
          it "does not render the client comment block" do
            get :show, format: :pdf
            pdf_text = extract_pdf_text(response)

            expect(pdf_text).not_to include("Client Comments")
          end
        end
      end

      context "for Tim (a gig worker with two gigs)" do
        let(:cbv_applicant) { create(:cbv_applicant, created_at: current_time, case_number: "ABC1234") }
        let(:account_id) { "019571bc-2f60-3955-d972-dbadfe0913a8" }
        let(:account_id_2) { "22222222-2222-2222-2222-222222222222" }
        let(:supported_jobs) { %w[accounts identity paystubs employment] }
        let(:errored_jobs) { [] }
        let(:cbv_flow) do
          create(:cbv_flow,
                 :completed,
                 :invited,
                 created_at: current_time,
                 cbv_applicant: cbv_applicant
          )
        end
        let!(:payroll_account_1) do
          create(
            :payroll_account,
            :argyle_fully_synced,
            with_errored_jobs: errored_jobs,
            cbv_flow: cbv_flow,
            aggregator_account_id: account_id,
            supported_jobs: supported_jobs,
            )
        end
        let!(:payroll_account_2) do
          create(
            :payroll_account,
            :argyle_fully_synced,
            with_errored_jobs: errored_jobs,
            cbv_flow: cbv_flow,
            aggregator_account_id: account_id_2,
            supported_jobs: supported_jobs,
            )
        end

        before do
          session[:cbv_flow_id] = cbv_flow.id
          argyle_stub_request_identities_response("tim")
          argyle_stub_request_paystubs_response("tim")
          argyle_stub_request_gigs_response("tim")
          argyle_stub_request_account_response("tim")
        end

        render_views

        it "renders both employers but only renders the footnote once" do
          get :show, format: :pdf
          pdf_text = extract_pdf_text(response)
          expect(response).to be_successful
          expect(pdf_text).to include("Employer 1")
          expect(pdf_text).to include("Employer 2")

          expect(pdf_text.scan("What does the information in the ‘Monthly Summary’ table mean? Self-employment").size).to eq(1)
          expect(pdf_text.scan("“Self-employment” is a label for a self-employed or 1099 contractor job from an online app (like Uber or Doordash).").size).to eq(1)
          expect(pdf_text.scan("“Accrued gross earnings” is the sum of all gross payments made in that month.").size).to eq(1)
          expect(pdf_text.scan("“Verified mileage expenses” are car-related expenses based on the miles driven and recorded in the Platform/App.").size).to eq(1)

          # This item renders fine in the browser and PDF. There is an environment test issue that causes the test to
          # fail if we are doing a count of the entire string in GH actions but not locally, so we are verifying the
          # parts instead.
          expect(pdf_text).to include("Total hours worked")
          expect(pdf_text).to include("is a sum of the time it took to complete each gig")
          expect(pdf_text).to include("monthly total shows when a payout happened")
        end

        it "renders the self-employment tags" do
          get :show, format: :pdf
          pdf_text = extract_pdf_text(response)
          expect(response).to be_successful

          expect(pdf_text).to include("Employer 1: Lyft Driver")
          expect(pdf_text).to include("Payments from Lyft Driver")
          expect(pdf_text).to include("Employer 2: Nava")
          expect(pdf_text).to include("Payments from Nava")
          expect(pdf_text.scan("Monthly summary").size).to eq(2)
          expect(pdf_text).to include("table mean?")
          expect(pdf_text.scan("Self-employment").size).to eq(8)
          expect(pdf_text.scan("“Self-employment”").size).to eq(1)
        end
      end

      context "for Sarah (a w2 worker)" do
        let(:cbv_applicant) { create(:cbv_applicant, created_at: current_time, case_number: "ABC1234") }
        let(:account_id) { "01956d5f-cb8d-af2f-9232-38bce8531f58" }
        let(:supported_jobs) { %w[accounts identity paystubs employment income] }
        let(:errored_jobs) { [] }
        let(:cbv_flow) do
          create(:cbv_flow,
                 :completed,
                 :invited,
                 created_at: current_time,
                 cbv_applicant: cbv_applicant
          )
        end
        let!(:payroll_account) do
          create(
            :payroll_account,
            :argyle_fully_synced,
            with_errored_jobs: errored_jobs,
            cbv_flow: cbv_flow,
            aggregator_account_id: account_id,
            supported_jobs: supported_jobs,
            )
        end

        before do
          session[:cbv_flow_id] = cbv_flow.id
          argyle_stub_request_identities_response("sarah")
          argyle_stub_request_paystubs_response("sarah")
          argyle_stub_request_gigs_response("sarah")
          argyle_stub_request_account_response("sarah")
          Timecop.freeze(Time.local(2025, 04, 1, 0, 0))
        end

        render_views

        it "renders properly" do
          get :show, format: :pdf
          pdf_text = extract_pdf_text(response)

          expect(response).to be_successful
          expect(pdf_text).to include("Pay date")
          expect(pdf_text).to include("Gross pay YTD")
          expect(pdf_text).to include("Pay period")
          expect(pdf_text).to include("Payment after taxes and deductions (net)")
          expect(pdf_text).to include("Deduction")
          expect(pdf_text).to include("Base Pay")

          expect(pdf_text).to include("$23.16 Hourly")
          expect(pdf_text).not_to include("Nil")
        end

        context "when the paystubs job failed" do
          # A usable account can still lack paystubs (e.g. Pinwheel with only
          # employment and identity), which leaves the employer's paystubs nil.
          before do
            allow_any_instance_of(PayrollAccount::Argyle).to receive(:job_succeeded?).and_call_original
            allow_any_instance_of(PayrollAccount::Argyle).to receive(:job_succeeded?).with("paystubs").and_return(false)
          end

          it "still renders the report, without paystub details" do
            get :show, format: :pdf
            pdf_text = extract_pdf_text(response)

            expect(response).to be_successful
            expect(pdf_text).to include("Employer 1")
            expect(pdf_text).not_to include("Gross pay YTD")
          end
        end
      end

      context "for Kim (a w2 worker with two w2s)" do
        let(:cbv_applicant) { create(:cbv_applicant, created_at: current_time, case_number: "ABC1234") }
        let(:account_id) { "01956d5f-cb8d-af2f-9232-38bce8531f58" }
        let(:account_id_2) { "22222222-2222-2222-2222-222222222222" }
        let(:supported_jobs) { %w[accounts identity paystubs employment income] }
        let(:errored_jobs) { [] }
        let(:cbv_flow) do
          create(:cbv_flow,
                 :completed,
                 :invited,
                 created_at: current_time,
                 cbv_applicant: cbv_applicant
          )
        end
        let!(:payroll_account) do
          create(
            :payroll_account,
            :argyle_fully_synced,
            with_errored_jobs: errored_jobs,
            cbv_flow: cbv_flow,
            aggregator_account_id: account_id,
            supported_jobs: supported_jobs,
            )
        end
        let!(:payroll_account_2) do
          create(
            :payroll_account,
            :argyle_fully_synced,
            with_errored_jobs: errored_jobs,
            cbv_flow: cbv_flow,
            aggregator_account_id: account_id_2,
            supported_jobs: supported_jobs,
            )
        end

        before do
          session[:cbv_flow_id] = cbv_flow.id
          argyle_stub_request_identities_response("kim")
          argyle_stub_request_paystubs_response("kim")
          argyle_stub_request_gigs_response("kim")
          argyle_stub_request_account_response("kim")
          Timecop.freeze(Time.local(2025, 04, 1, 0, 0))
        end

        render_views

        it "renders both employers but only renders the footnote once" do
          get :show, format: :pdf
          pdf_text = extract_pdf_text(response)
          expect(response).to be_successful
          expect(pdf_text).to include("Employer 1")
          expect(pdf_text).to include("Employer 2")
          expect(pdf_text.scan("What does the information in the ‘Monthly Summary’ table me").size).to eq(1)
        end

        it "does not render self-employment tags for w-2 jobs" do
          get :show, format: :pdf
          pdf_text = extract_pdf_text(response)
          expect(response).to be_successful

          expect(pdf_text.scan("Employer 1: Whole Foods Self-employment").size).to eq(0)
          expect(pdf_text.scan("Payments from Lyft Driver Self-employment").size).to eq(0)
          expect(pdf_text.scan("Employer 2: Nava Self-employment").size).to eq(0)
          expect(pdf_text.scan("Payments from Nava Self-employment").size).to eq(0)

          expect(pdf_text.scan("Monthly summary Self-employment").size).to eq(0)

          expect(pdf_text.scan("What does the information in the ‘Monthly Summary’ table mean? Self-employment").size).to eq(0)
        end
      end

      context "for Joe Null who has a null value in base_pay" do
        let(:cbv_applicant) { create(:cbv_applicant, created_at: current_time, case_number: "ABC1234") }
        let(:account_id) { "01956d62-18a0-090f-bc09-2ac44b7edf99" }
        let(:supported_jobs) { %w[accounts identity paystubs employment income] }
        let(:errored_jobs) { [] }
        let(:cbv_flow) do
          create(:cbv_flow,
                 :completed,
                 :invited,
                 created_at: current_time,
                 cbv_applicant: cbv_applicant
          )
        end
        let!(:payroll_account) do
          create(
            :payroll_account,
            :argyle_fully_synced,
            with_errored_jobs: errored_jobs,
            cbv_flow: cbv_flow,
            aggregator_account_id: account_id,
            supported_jobs: supported_jobs,
            )
        end

        before do
          session[:cbv_flow_id] = cbv_flow.id
          argyle_stub_request_identities_response("joe_null_total_hours")
          argyle_stub_request_paystubs_response("joe_null_total_hours")
          argyle_stub_request_gigs_response("joe_null_total_hours")
          argyle_stub_request_account_response("joe_null_total_hours")
          Timecop.freeze(Time.local(2025, 04, 1, 0, 0))
        end

        render_views

        it "renders properly" do
          get :show, format: :pdf
          pdf_text = extract_pdf_text(response)

          expect(response).to be_successful
          expect(pdf_text).to include("Rate not available.")
        end
      end

      context "for GPL Bethany whose income base compensation does not match the implied base rate in a paystub" do
        let(:current_time) { Date.parse('2025-04-01') }
        let(:cbv_applicant) { create(:cbv_applicant, created_at: current_time, case_number: "ABC1234") }
        let(:account_id) { "01956d5f-cb8d-af2f-9232-38bce8531f58" }
        let(:supported_jobs) { %w[accounts identity paystubs employment income] }
        let(:errored_jobs) { [] }
        let(:cbv_flow) do
          create(:cbv_flow,
                 :completed,
                 :invited,
                 created_at: current_time,
                 cbv_applicant: cbv_applicant
          )
        end
        let!(:payroll_account) do
          create(
            :payroll_account,
            :argyle_fully_synced,
            with_errored_jobs: errored_jobs,
            cbv_flow: cbv_flow,
            aggregator_account_id: account_id,
            supported_jobs: supported_jobs,
            )
        end

        before do
          session[:cbv_flow_id] = cbv_flow.id
          argyle_stub_request_identities_response("gpl_bethany")
          argyle_stub_request_paystubs_response("gpl_bethany")
          argyle_stub_request_gigs_response("gpl_bethany")
          argyle_stub_request_account_response("gpl_bethany")
          Timecop.freeze(Time.local(2025, 04, 1, 0, 0))
        end

        render_views

        it "renders properly" do
          get :show, format: :pdf
          pdf_text = extract_pdf_text(response)

          expect(response).to be_successful
          expect(pdf_text).to include("Rate varies. See paystubs below.")
        end
      end
    end
  end

  describe "#update" do
    let(:supported_jobs) { %w[accounts income paystubs employment identity] }
    let(:errored_jobs) { [] }
    let(:current_time) { Date.parse('2024-06-18') }
    let(:cbv_applicant) { create(:cbv_applicant, created_at: current_time, case_number: "ABC1234") }
    #    let(:pinwheel_report) { build(:pinwheel_report, :with_pinwheel_account) }
    let(:argyle_report) { build(:argyle_report, :with_argyle_account) }

    let(:cbv_flow) do
      create(:cbv_flow,
             :invited,
             :with_argyle_account,
             with_errored_jobs: errored_jobs,
             created_at: current_time,
             supported_jobs: supported_jobs,
             cbv_applicant: cbv_applicant
      )
    end

    before do
      cbv_applicant.update(snap_application_date: current_time)
      cbv_flow.payroll_accounts.first.update(aggregator_account_id: "03e29160-f7e7-4a28-b2d8-813640e030d3")

      session[:cbv_flow_id] = cbv_flow.id
      sign_in sandbox_user
      # pinwheel_stub_request_end_user_accounts_response
      # pinwheel_stub_request_end_user_paystubs_response
      # pinwheel_stub_request_employment_info_response
      # pinwheel_stub_request_income_metadata_response
      # pinwheel_stub_request_identity_response
      allow(Aggregators::AggregatorReports::ArgyleReport).to receive(:new).and_return(argyle_report)
      # The injected report is pre-hydrated by the factory and its argyle_service
      # is nil; fetch_report_data now re-raises instead of swallowing, so stub
      # fetch to a no-op rather than letting it call the (nil) service.
      allow(argyle_report).to receive(:fetch)
    end

    context "without consent" do
      it "redirects back with an alert" do
        expect(CaseWorkerTransmitterJob).not_to receive(:perform_later)
        patch :update
        expect(response).to redirect_to(cbv_flow_submit_path)
        expect(flash[:alert]).to be_present
        expect(flash[:alert]).to eq("Please check the legal agreement box to share your report.")
      end
    end

    context "with consent" do
      it "queues a job and redirects to success screen" do
        expect(CaseWorkerTransmitterJob).to receive(:perform_later).with(cbv_flow.id)
        patch :update, params: { cbv_flow: { consent_to_authorized_use: "1" } }
        expect(response).to redirect_to({ controller: :successes, action: :show })
      end

      it "queues the deliveries even if tracking the share event fails" do
        allow(controller).to receive(:track_shared_income_summary_event).and_raise("tracking failed")
        expect(CaseWorkerTransmitterJob).to receive(:perform_later).with(cbv_flow.id)

        expect { patch :update, params: { cbv_flow: { consent_to_authorized_use: "1" } } }
          .to raise_error("tracking failed")
      end
    end

    it "generates a confirmation code" do
      expect(cbv_flow.confirmation_code).to be_nil

      patch :update, params: { cbv_flow: { consent_to_authorized_use: "1" } }

      expect(cbv_flow.reload.confirmation_code).to be_present
      expect(cbv_flow.confirmation_code).to start_with(cbv_flow.client_agency_id.gsub("_", "").upcase)
    end

    it "removes underscores from the agency name in the confirmation code" do
      cbv_flow.update!(client_agency_id: "az_des")
      expect(cbv_flow.confirmation_code).to be_nil

      patch :update, params: { cbv_flow: { consent_to_authorized_use: "1" } }

      expect(cbv_flow.reload.confirmation_code).to start_with("AZDES")
    end


    it "removes underscores from the agency name in the confirmation code" do
      cbv_flow.update!(client_agency_id: "pa_dhs")
      expect(cbv_flow.confirmation_code).to be_nil

      patch :update, params: { cbv_flow: { consent_to_authorized_use: "1" } }

      expect(cbv_flow.reload.confirmation_code).to start_with("PADHS")
    end

    it "does not overwrite an existing confirmation code" do
      existing_code = "SANDBOX123"
      cbv_flow.update(confirmation_code: existing_code)

      patch :update, params: { cbv_flow: { consent_to_authorized_use: "1" } }

      expect(cbv_flow.reload.confirmation_code).to eq(existing_code)
    end

    describe "ApplicantSharedIncomeSummary event" do
      let(:event_logger) { instance_double(GenericEventTracker) }

      before do
        allow(controller).to receive(:event_logger).and_return(event_logger)
        allow(event_logger).to receive(:track)
      end

      it "is tracked once when the applicant shares their report" do
        patch :update, params: { cbv_flow: { consent_to_authorized_use: "1" } }

        expect(event_logger).to have_received(:track).with(
          "ApplicantSharedIncomeSummary",
          anything,
          hash_including(
            cbv_flow_id: cbv_flow.id,
            client_agency_id: cbv_flow.client_agency_id,
            account_count: cbv_flow.fully_synced_payroll_accounts.count,
            paystub_count: argyle_report.paystubs.count
          )
        ).once
      end

      it "does not include a transmission method" do
        patch :update, params: { cbv_flow: { consent_to_authorized_use: "1" } }

        expect(event_logger).to have_received(:track).with(
          "ApplicantSharedIncomeSummary",
          anything,
          hash_excluding(:transmission_method, :cbv_flow_transmission_id)
        )
      end

      it "does not claim the share when another request already created the confirmation code" do
        # Simulates a double-click: this request loaded the flow before the
        # other one saved its confirmation code.
        stale_flow = CbvFlow.find(cbv_flow.id)
        cbv_flow.update!(confirmation_code: "SANDBOX123")

        expect(controller.send(:assign_confirmation_code_once!, stale_flow)).to be(false)
        expect(cbv_flow.reload.confirmation_code).to eq("SANDBOX123")
      end

      it "is not tracked without consent" do
        patch :update

        expect(event_logger).not_to have_received(:track).with("ApplicantSharedIncomeSummary", anything, anything)
      end

      it "is not tracked again once the report has been shared" do
        cbv_flow.update!(confirmation_code: "SANDBOX123", consented_to_authorized_use_at: Time.current)

        patch :update, params: { cbv_flow: { consent_to_authorized_use: "1" } }

        expect(event_logger).not_to have_received(:track).with("ApplicantSharedIncomeSummary", anything, anything)
      end
    end
  end
end
