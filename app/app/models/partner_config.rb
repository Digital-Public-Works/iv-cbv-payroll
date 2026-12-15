class PartnerConfig < ApplicationRecord
  has_many :partner_transmission_methods, dependent: :destroy
  has_many :partner_transmission_configs, dependent: :destroy
  has_many :partner_application_attributes, dependent: :destroy
  has_many :partner_attribute_usages, dependent: :destroy
  has_many :partner_translations, dependent: :destroy

  validates :partner_id, uniqueness: true
  validates :argyle_enabled, inclusion: { in: [ true, false ] }
  validates :pinwheel_enabled, inclusion: { in: [ true, false ] }
  validates :argyle_environment, inclusion: { in: Aggregators::Sdk::ArgyleService::ENVIRONMENTS.keys.map(&:to_s) }, allow_nil: true
  validates :pinwheel_environment, inclusion: { in: Aggregators::Sdk::PinwheelService::ENVIRONMENTS.keys.map(&:to_s) }, allow_nil: true
  validates :percent_argyle, :percent_pinwheel, numericality: { only_integer: true, in: 0..100 }
  validate :at_least_one_provider_enabled
  validate :provider_percentages_total_100

  def supported_providers
    providers = []
    if argyle_enabled
      providers << :argyle
    end
    if pinwheel_enabled
      providers << :pinwheel
    end
    providers
  end

  private

  def at_least_one_provider_enabled
    errors.add(:base, "At least one payroll provider (Argyle or Pinwheel) must be enabled") unless argyle_enabled || pinwheel_enabled
  end

  def provider_percentages_total_100
    return unless percent_argyle.is_a?(Integer) && percent_pinwheel.is_a?(Integer)

    errors.add(:base, "percent_argyle and percent_pinwheel must add up to 100") unless percent_argyle + percent_pinwheel == 100
  end
end
