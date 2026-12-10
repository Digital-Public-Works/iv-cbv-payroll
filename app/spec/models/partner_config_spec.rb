require "rails_helper"

RSpec.describe PartnerConfig, type: :model do
  describe "validations" do
    subject { described_class.new(partner_id: "test", argyle_enabled: true, pinwheel_enabled: true) }

    it "is valid with defaults" do
      expect(subject).to be_valid
    end

    it "validates that percentages sum to 100" do
      subject.percent_pinwheel = 50
      subject.percent_argyle = 40
      expect(subject).not_to be_valid
      expect(subject.errors[:base]).to include("Percentages must sum to 100")

      subject.percent_argyle = 50
      expect(subject).to be_valid
    end

    it "validates numericality of percent_pinwheel" do
      subject.percent_pinwheel = -1
      expect(subject).not_to be_valid
      subject.percent_pinwheel = 101
      expect(subject).not_to be_valid
    end

    it "validates numericality of percent_argyle" do
      subject.percent_argyle = -1
      expect(subject).not_to be_valid
      subject.percent_argyle = 101
      expect(subject).not_to be_valid
    end
  end
end
