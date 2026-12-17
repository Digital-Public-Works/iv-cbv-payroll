require "rails_helper"

RSpec.describe ClientAgency do
  context "invalid config" do
    describe "#initialize" do
      context "missing id" do
        let(:partner_config) do
          pc = PartnerConfig.create!(
            partner_id: 'test_missing_id',
            name: 'Foo Agency Name',
            timezone: 'America/Los_Angeles',
            argyle_environment: 'sandbox',
            pay_income_days_w2: 90,
            pay_income_days_gig: 182
          )
          pc.partner_transmission_methods.create!(method_type: :shared_email)
          pc.update_column(:partner_id, '')
          pc.reload
        end

        it "raises an error" do
          expect do
            ClientAgencyConfig::ClientAgency.new(partner_config)
          end.to raise_error(ArgumentError, "Client Agency missing id")
        end
      end

      context "missing agency name" do
        let(:partner_config) do
          pc = PartnerConfig.create!(
            partner_id: 'test_missing_name',
            name: 'placeholder',
            timezone: 'America/Los_Angeles',
            argyle_environment: 'sandbox',
            pay_income_days_w2: 90,
            pay_income_days_gig: 182
          )
          pc.partner_transmission_methods.create!(method_type: :shared_email)
          pc.update_column(:name, '')
          pc.reload
        end

        it "raises an error" do
          expect do
            ClientAgencyConfig::ClientAgency.new(partner_config)
          end.to raise_error(ArgumentError, /missing required attribute `name`/)
        end
      end

      context "missing timezone" do
        let(:sample_config) do
          pc = PartnerConfig.create!(
            partner_id: 'test_missing_tz',
            name: 'foo',
            timezone: 'placeholder',
            argyle_environment: 'sandbox',
            pay_income_days_w2: 90,
            pay_income_days_gig: 182
          )
          pc.partner_transmission_methods.create!(method_type: :shared_email)
          pc.update_column(:timezone, '')
          pc.reload
        end

        it "raises an error" do
          expect do
            ClientAgencyConfig::ClientAgency.new(sample_config)
          end.to raise_error(ArgumentError, /missing required attribute `timezone`/)
        end
      end

      context "incorrect pay income w2 configuration" do
        let(:sample_config) do
          pc = PartnerConfig.create!(
            partner_id: 'test_bad_w2',
            name: 'foo',
            timezone: 'America/Los_Angeles',
            argyle_environment: 'sandbox',
            pay_income_days_w2: 0,
            pay_income_days_gig: 182
          )
          pc.partner_transmission_methods.create!(method_type: :shared_email)
          pc
        end

        it "raises an error" do
          expect do
            ClientAgencyConfig::ClientAgency.new(sample_config)
          end.to raise_error(ArgumentError, "Client Agency test_bad_w2 invalid value for pay_income_days.w2")
        end
      end

      context "incorrect pay income gig configuration" do
        let(:sample_config) do
          pc = PartnerConfig.create!(
            partner_id: 'test_bad_gig',
            name: 'foo',
            timezone: 'America/Los_Angeles',
            argyle_environment: 'sandbox',
            pay_income_days_w2: 90,
            pay_income_days_gig: 0
          )
          pc.partner_transmission_methods.create!(method_type: :shared_email)
          pc
        end

        it "raises an error" do
          expect do
            ClientAgencyConfig::ClientAgency.new(sample_config)
          end.to raise_error(ArgumentError, "Client Agency test_bad_gig invalid value for pay_income_days.gig")
        end
      end

      context "missing transmission method" do
        let(:sample_config) do
          PartnerConfig.create!(
            partner_id: 'test_no_tm',
            name: 'foo',
            timezone: 'America/Los_Angeles',
            argyle_environment: 'sandbox',
            pay_income_days_w2: 90,
            pay_income_days_gig: 182,
            partner_identifier_name: 'case_number'
          )
          # No transmission methods created
        end

        it "raises an error" do
          expect do
            ClientAgencyConfig::ClientAgency.new(sample_config)
          end.to raise_error(ArgumentError, "Client Agency test_no_tm must have at least one transmission method configured")
        end
      end
    end
  end

  context "include_paystubs" do
    let(:partner_config) do
      pc = PartnerConfig.create!(
        partner_id: 'foo',
        name: 'foo',
        timezone: 'America/Los_Angeles',
        argyle_environment: 'sandbox',
        pay_income_days_w2: 90,
        pay_income_days_gig: 182,
        partner_identifier_name: 'case_number'
      )
      pc.partner_transmission_methods.create!(method_type: :shared_email)
      pc
    end

    it "is false by default" do
      expect(ClientAgencyConfig::ClientAgency.new(partner_config).include_paystubs).to be(false)
    end

    it "is true when the partner config has it set" do
      partner_config.update!(include_paystubs: true)
      expect(ClientAgencyConfig::ClientAgency.new(partner_config).include_paystubs).to be(true)
    end
  end

  context "encourage_link_sharing" do
    let(:partner_config) do
      pc = PartnerConfig.create!(
        partner_id: 'foo',
        name: 'foo',
        timezone: 'America/Los_Angeles',
        argyle_environment: 'sandbox',
        pay_income_days_w2: 90,
        pay_income_days_gig: 182,
        partner_identifier_name: 'case_number'
      )
      pc.partner_transmission_methods.create!(method_type: :shared_email)
      pc
    end

    it "is true by default" do
      expect(ClientAgencyConfig::ClientAgency.new(partner_config).encourage_link_sharing).to be(true)
    end

    it "is false when the partner config has it disabled" do
      partner_config.update!(encourage_link_sharing: false)
      expect(ClientAgencyConfig::ClientAgency.new(partner_config).encourage_link_sharing).to be(false)
    end
  end

  context "client-provided information flags" do
    let(:partner_config) do
      pc = PartnerConfig.create!(
        partner_id: 'foo',
        name: 'foo',
        timezone: 'America/Los_Angeles',
        argyle_environment: 'sandbox',
        pay_income_days_w2: 90,
        pay_income_days_gig: 182,
        partner_identifier_name: 'case_number'
      )
      pc.partner_transmission_methods.create!(method_type: :shared_email)
      pc
    end

    it "allows user comments and outside jobs by default" do
      agency = ClientAgencyConfig::ClientAgency.new(partner_config)
      expect(agency.allow_user_comment).to be(true)
      expect(agency.allow_outside_jobs).to be(true)
    end

    it "reads both flags from the partner config" do
      partner_config.update!(allow_user_comment: false, allow_outside_jobs: false)
      agency = ClientAgencyConfig::ClientAgency.new(partner_config)
      expect(agency.allow_user_comment).to be(false)
      expect(agency.allow_outside_jobs).to be(false)
    end

    describe "#collects_client_provided_information?" do
      it "is true when only user comments are allowed" do
        partner_config.update!(allow_outside_jobs: false)
        expect(ClientAgencyConfig::ClientAgency.new(partner_config).collects_client_provided_information?).to be(true)
      end

      it "is true when only outside jobs are asked about" do
        partner_config.update!(allow_user_comment: false)
        expect(ClientAgencyConfig::ClientAgency.new(partner_config).collects_client_provided_information?).to be(true)
      end

      it "is true when only applicant-supplied attributes are collected" do
        partner_config.update!(allow_user_comment: false, allow_outside_jobs: false)
        agency = ClientAgencyConfig::ClientAgency.new(partner_config)
        allow(agency).to receive(:applicant_supplied_attribute_names).and_return([ "first_name" ])
        expect(agency.collects_client_provided_information?).to be(true)
      end

      it "is false when the partner collects nothing from the client" do
        partner_config.update!(allow_user_comment: false, allow_outside_jobs: false)
        expect(ClientAgencyConfig::ClientAgency.new(partner_config).collects_client_provided_information?).to be(false)
      end
    end
  end
end
