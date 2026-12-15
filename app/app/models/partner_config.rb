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
end
