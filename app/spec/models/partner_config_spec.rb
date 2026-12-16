require "rails_helper"

RSpec.describe PartnerConfig, type: :model do
  subject(:partner_config) { build(:partner_config, partner_id: "provider_spec", domain: "provider-spec") }

  describe "payroll provider validations" do
    it "is valid with the defaults (Argyle only, 100/0)" do
      expect(partner_config).to have_attributes(argyle_enabled: true, pinwheel_enabled: false, percent_argyle: 100, percent_pinwheel: 0)
      expect(partner_config).to be_valid
    end

    it "requires at least one provider to be enabled" do
      partner_config.argyle_enabled = false

      expect(partner_config).not_to be_valid
      expect(partner_config.errors[:base]).to include(/At least one payroll provider/)
    end

    it "requires the percentages to add up to 100" do
      partner_config.percent_pinwheel = 50

      expect(partner_config).not_to be_valid
      expect(partner_config.errors[:base]).to include(/must add up to 100/)
    end

    it "accepts a split that adds up to 100" do
      partner_config.assign_attributes(pinwheel_enabled: true, percent_argyle: 25, percent_pinwheel: 75)

      expect(partner_config).to be_valid
    end

    it "requires each percentage to be a whole number from 0 to 100" do
      partner_config.assign_attributes(percent_argyle: 150, percent_pinwheel: -50)

      expect(partner_config).not_to be_valid
      expect(partner_config.errors.attribute_names).to include(:percent_argyle, :percent_pinwheel)
    end

    it "only allows known Pinwheel environments (sandbox, development and production)" do
      %w[staging].each do |environment|
        partner_config.pinwheel_environment = environment

        expect(partner_config).not_to be_valid
        expect(partner_config.errors[:pinwheel_environment]).to be_present
      end

      %w[sandbox development production].each do |environment|
        partner_config.pinwheel_environment = environment

        expect(partner_config).to be_valid
      end
    end
  end
end
