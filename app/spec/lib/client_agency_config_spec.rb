require "rails_helper"

RSpec.describe ClientAgencyConfig do
  before(:all) do
    ActiveRecord::Base.connection.disable_referential_integrity do
      # PartnerApplicationAttribute.delete_all
      # PartnerConfig.delete_all
    end
  end

  before do
    # Avoid reporting validation warnings to New Relic during these specs.
    allow(NewRelic::Agent).to receive(:notice_error) if defined?(NewRelic::Agent)
  end

  let!(:sample_config) do
    pc = PartnerConfig.create!(
      partner_id: 'foo',
      name: 'Foo Agency Name',
      timezone: 'America/Los_Angeles',
      argyle_environment: 'sandbox',
      pay_income_days_w2: 90,
      pay_income_days_gig: 182,
      partner_identifier_name: 'first_name'
    )
    pc.partner_transmission_methods.create!(method_type: :shared_email)
    pc
  end

  let!(:sample_attr) do
    PartnerApplicationAttribute.create!(
      partner_config: sample_config,
      name: 'first_name',
      description: 'Applicant First Name',
      data_type: :string
    )
  end

  describe "#initialize" do
    it "loads the client agency config" do
      expect do
        described_class.new(true)
      end.not_to raise_error
    end
  end

  describe "#client_agency_ids" do
    it "returns the IDs" do
      config = described_class.new(true)
      expect(config.client_agency_ids).to include("foo")
    end
  end

  describe "for a particular client agency" do
    it "returns the config for that agency" do
      config = described_class.new(true)
      expect(config["foo"].agency_name).to eq("Foo Agency Name")
    end
  end

  describe "path_prefix validation for s3 transmission methods" do
    let!(:s3_partner) do
      pc = PartnerConfig.create!(
        partner_id: "bad_s3",
        name: "Bad S3 Partner",
        timezone: "America/Los_Angeles",
        argyle_environment: "sandbox",
        pay_income_days_w2: 90,
        pay_income_days_gig: 90,
        partner_identifier_name: "first_name"
      )
      ptm = pc.partner_transmission_methods.create!(method_type: :s3)
      ptm.partner_transmission_configs.create!(key: "path_prefix", value: bad_prefix, is_encrypted: false)
      pc
    end

    context "when path_prefix starts with /" do
      let(:bad_prefix) { "/inbox" }

      it "is unavailable and logs an error instead of raising when requested" do
        allow(Rails.logger).to receive(:error)
        config = described_class.new(true)

        result = nil
        expect { result = config["bad_s3"] }.not_to raise_error
        expect(result).to be_nil
        expect(Rails.logger).to have_received(:error)
          .with(%r{bad_s3 failed validation.*must not start with '/'}).at_least(:once)
      end

      it "does not rebuild (and re-report) the broken partner on every request" do
        allow(Rails.logger).to receive(:error)
        config = described_class.new(true)

        expect(PartnerConfig).to receive(:find_by).with(partner_id: "bad_s3").once.and_call_original

        3.times { expect(config["bad_s3"]).to be_nil }
      end

      it "logs the failure during the boot validation pass without raising" do
        allow(Rails.logger).to receive(:error)

        expect { described_class.new(true).validate_all }.not_to raise_error
        expect(Rails.logger).to have_received(:error)
          .with(%r{bad_s3 failed validation.*must not start with '/'})
      end
    end

    context "when path_prefix is a relative path" do
      let(:bad_prefix) { "inbox/prod" }

      it "loads the agency without raising" do
        config = described_class.new(true)
        expect(config["bad_s3"]).to be_present
      end
    end
  end

  describe "lazy loading" do
    it "does not construct any agency when the instance is created" do
      expect(ClientAgencyConfig::ClientAgency).not_to receive(:new)
      described_class.new(true)
    end

    it "loads an agency from the database on first access and memoizes it" do
      config = described_class.new(true)

      expect(PartnerConfig).to receive(:find_by).with(partner_id: "foo").once.and_call_original

      2.times { expect(config["foo"].agency_name).to eq("Foo Agency Name") }
    end

    it "returns nil for an unknown agency without querying for it" do
      config = described_class.new(true)

      expect(PartnerConfig).not_to receive(:find_by)

      5.times { expect(config["ghost"]).to be_nil }
    end

    it "answers any number of distinct unknown ids and domains without a query once the known keys are loaded" do
      config = described_class.new(true)
      config["warm_up"]
      queries = []
      callback = ->(*, payload) { queries << payload[:sql] }

      ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
        100.times do |i|
          expect(config["ghost_#{i}"]).to be_nil
          expect(config.find_by_domain("ghost-#{i}")).to be_nil
        end
      end

      expect(queries).to be_empty
    end

    it "reloads the known keys once their TTL expires" do
      config = described_class.new(true)
      fake_time = 0.0
      allow(config).to receive(:now) { fake_time }

      expect(PartnerConfig).to receive(:select).twice.and_call_original

      config["ghost"]

      fake_time = ClientAgencyConfig::KNOWN_KEYS_TTL_SECONDS - 1
      config["ghost"]

      fake_time = ClientAgencyConfig::KNOWN_KEYS_TTL_SECONDS + 1
      config["ghost"]
    end

    it "picks up a partner added after the known keys were loaded, at the next version check" do
      config = described_class.new(true)
      fake_time = 0.0
      allow(config).to receive(:now) { fake_time }

      expect(config["late_arrival"]).to be_nil

      pc = PartnerConfig.create!(
        partner_id: "late_arrival",
        name: "Late Arrival Agency",
        timezone: "America/Los_Angeles",
        argyle_environment: "sandbox",
        pay_income_days_w2: 90,
        pay_income_days_gig: 182,
        partner_identifier_name: "first_name"
      )
      pc.partner_transmission_methods.create!(method_type: :shared_email)

      # Before the next version check, the snapshot is used as is.
      fake_time = ClientAgencyConfig::VERSION_CHECK_SECONDS - 1
      expect(config["late_arrival"]).to be_nil

      # The check sees partner_configs changed and reloads the snapshot.
      fake_time = ClientAgencyConfig::VERSION_CHECK_SECONDS + 1
      expect(config["late_arrival"]&.agency_name).to eq("Late Arrival Agency")
    end

    it "makes a new partner routable immediately in development" do
      allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("development"))
      config = described_class.new(true)

      expect(config["late_arrival"]).to be_nil

      pc = PartnerConfig.create!(
        partner_id: "late_arrival",
        name: "Late Arrival Agency",
        timezone: "America/Los_Angeles",
        argyle_environment: "sandbox",
        pay_income_days_w2: 90,
        pay_income_days_gig: 182,
        partner_identifier_name: "first_name"
      )
      pc.partner_transmission_methods.create!(method_type: :shared_email)

      expect(config["late_arrival"]&.agency_name).to eq("Late Arrival Agency")
    end

    it "only admits partners active in the current environment" do
      sample_config.update!(active_demo: false, active_prod: false)
      config = described_class.new(false)

      expect(PartnerConfig).not_to receive(:find_by)

      expect(config["foo"]).to be_nil
    end

    it "returns nil for a blank id without touching the database" do
      config = described_class.new(true)

      expect(PartnerConfig).not_to receive(:find_by)

      expect(config[nil]).to be_nil
      expect(config[""]).to be_nil
    end

    it "serves a cached agency without re-querying while the entry is fresh" do
      config = described_class.new(true)
      fake_time = 0.0
      allow(config).to receive(:now) { fake_time }

      expect(PartnerConfig).to receive(:find_by).with(partner_id: "foo").once.and_call_original

      config["foo"]
      fake_time = ClientAgencyConfig::CACHE_TTL_SECONDS - 1
      config["foo"]
    end

    it "reloads on every lookup in development so config edits are immediate" do
      allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("development"))
      config = described_class.new(true)

      expect(PartnerConfig).to receive(:find_by).with(partner_id: "foo").twice.and_call_original

      config["foo"]
      config["foo"]
    end

    it "picks up a change made by another process at the next version check, well before the TTL" do
      config = described_class.new(true)
      fake_time = 0.0
      allow(config).to receive(:now) { fake_time }

      expect(config["foo"].agency_name).to eq("Foo Agency Name")

      # Another process edits the partner; this process's cache isn't told.
      sample_config.update!(name: "Renamed Foo Agency")

      # Before the next version check: the cached value is returned.
      fake_time = ClientAgencyConfig::VERSION_CHECK_SECONDS - 1
      expect(config["foo"].agency_name).to eq("Foo Agency Name")

      # The check sees updated_at moved and reloads.
      fake_time = ClientAgencyConfig::VERSION_CHECK_SECONDS + 1
      expect(config["foo"].agency_name).to eq("Renamed Foo Agency")
    end

    it "keeps serving the cached agency without reloading when the version is unchanged" do
      config = described_class.new(true)
      fake_time = 0.0
      allow(config).to receive(:now) { fake_time }

      expect(PartnerConfig).to receive(:find_by).with(partner_id: "foo").once.and_call_original

      config["foo"]
      [ 6, 12, 60, 300 ].each do |t|
        fake_time = t
        expect(config["foo"].agency_name).to eq("Foo Agency Name")
      end
    end

    it "checks the version at most once per interval" do
      config = described_class.new(true)
      fake_time = 0.0
      allow(config).to receive(:now) { fake_time }
      config["foo"]

      allow(config).to receive(:partner_version).and_call_original
      fake_time = ClientAgencyConfig::VERSION_CHECK_SECONDS + 1
      3.times { config["foo"] }

      expect(config).to have_received(:partner_version).once
    end

    it "stops serving a partner deactivated by another process at the next version check" do
      config = described_class.new(false)
      allow(config).to receive(:demo_mode?).and_return(true)
      sample_config.update!(active_demo: true)
      fake_time = 0.0
      allow(config).to receive(:now) { fake_time }

      expect(config["foo"]).to be_present

      sample_config.update!(active_demo: false)
      fake_time = ClientAgencyConfig::VERSION_CHECK_SECONDS + 1

      expect(config["foo"]).to be_nil
    end

    it "still reloads once the TTL expires" do
      config = described_class.new(true)
      fake_time = 0.0
      allow(config).to receive(:now) { fake_time }

      expect(PartnerConfig).to receive(:find_by).with(partner_id: "foo").twice.and_call_original

      config["foo"]
      fake_time = ClientAgencyConfig::CACHE_TTL_SECONDS + 1
      config["foo"]
    end
  end

  describe "#find_by_domain" do
    it "resolves an agency by its configured domain" do
      config = described_class.new(true)
      agency = config.find_by_domain("sandbox")

      expect(agency).to be_present
      expect(agency.id).to eq("sandbox")
    end

    it "returns nil for an unrecognized domain" do
      config = described_class.new(true)
      expect(config.find_by_domain("not-a-domain")).to be_nil
    end

    it "answers an unrecognized domain without querying for it" do
      config = described_class.new(true)

      expect(PartnerConfig).not_to receive(:find_by)

      3.times { expect(config.find_by_domain("not-a-domain")).to be_nil }
    end
  end

  describe "#require_applicant_information_on_invitation" do
    it "defaults to false when the partner requires nothing on an invitation" do
      config = described_class.new(true)
      agency = config["foo"]

      expect(agency.require_applicant_information_on_invitation).to be(false)
    end

    it "is true when an attribute is required in the invitation context" do
      PartnerAttributeUsage.create!(
        partner_config: sample_config,
        context: PartnerAttributeUsage::INVITATION,
        name: sample_attr.name,
        required: true
      )
      config = described_class.new(true)
      agency = config["foo"]

      expect(agency.require_applicant_information_on_invitation).to be(true)
    end
  end

  describe "attribute usages" do
    before do
      PartnerApplicationAttribute.create!(
        partner_config: sample_config, name: "last_name", description: "Last", data_type: :string
      )
      PartnerAttributeUsage.create!(
        partner_config: sample_config, context: PartnerAttributeUsage::APPLICANT_INPUT_PAGE,
        name: "last_name", required: true, position: 1
      )
      PartnerAttributeUsage.create!(
        partner_config: sample_config, context: PartnerAttributeUsage::APPLICANT_INPUT_PAGE,
        name: "first_name", required: false, position: 0
      )
    end

    let(:agency) { described_class.new(true)["foo"] }

    it "exposes each context's attributes in configured order" do
      expect(agency.attribute_names_for(PartnerAttributeUsage::APPLICANT_INPUT_PAGE)).to eq(%w[first_name last_name])
    end

    it "reports which of them are required there" do
      expect(agency.required_attributes_for(PartnerAttributeUsage::APPLICANT_INPUT_PAGE)).to eq(%w[last_name])
      expect(agency.required_for?(PartnerAttributeUsage::APPLICANT_INPUT_PAGE, "first_name")).to be(false)
    end

    it "is empty for a context the partner has not configured" do
      expect(agency.attribute_names_for(PartnerAttributeUsage::LANDING_PAGE)).to be_empty
    end

    it "drops a usage naming an attribute the partner does not define" do
      PartnerAttributeUsage.create!(
        partner_config: sample_config, context: PartnerAttributeUsage::LANDING_PAGE,
        name: "not_defined", required: true
      )

      expect(agency.attribute_names_for(PartnerAttributeUsage::LANDING_PAGE)).to be_empty
    end

    it "exposes validation_regex and required_for_submit from the attribute" do
      sample_attr.update!(validation_regex: '\A\d+\z', required_for_submit: true)

      expect(agency.validation_regex_for("first_name")).to eq('\A\d+\z')
      expect(agency.required_for_submit_attributes).to eq(%w[first_name])
    end
  end

  describe "#validate_all" do
    let!(:partner_without_attributes) do
      pc = PartnerConfig.create!(
        partner_id: 'no_attrs',
        name: 'No Attributes Agency',
        timezone: 'America/Los_Angeles',
        argyle_environment: 'sandbox',
        pay_income_days_w2: 90,
        pay_income_days_gig: 90,
        partner_identifier_name: 'first_name'
      )
      pc.partner_transmission_methods.create!(method_type: :shared_email)
      pc
    end

    it "logs an error for a partner missing application attributes without raising" do
      allow(Rails.logger).to receive(:error)

      expect { described_class.new(true).validate_all }.not_to raise_error
      expect(Rails.logger).to have_received(:error)
        .with(/no_attrs has no partner_application_attributes/)
    end

    it "warns lazily on the live request that loads the misconfigured partner" do
      allow(Rails.logger).to receive(:error)
      config = described_class.new(true)

      expect(config["no_attrs"]).to be_present
      expect(Rails.logger).to have_received(:error)
        .with(/no_attrs has no partner_application_attributes/)
    end
  end
end
