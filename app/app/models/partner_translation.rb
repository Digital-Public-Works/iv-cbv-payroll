class PartnerTranslation < ApplicationRecord
  belongs_to :partner_config

  validates :locale, presence: true
  validates :key, presence: true, uniqueness: { scope: [ :partner_config_id, :locale ] }
  validates :value, presence: true

  after_save :expire_cache
  after_destroy :expire_cache

  def self.cache_key_for(partner_config_id, locale, translation_key, version: nil)
    version_segment = version ? "#{version.utc.strftime('%Y%m%d%H%M%S%6N')}/" : ""
    "partner_translation/#{partner_config_id}/#{version_segment}#{locale}/#{translation_key}"
  end

  private

  def expire_cache
    Rails.cache.delete_matched(
      %r{\Apartner_translation/#{partner_config_id}/(?:\d+/)?#{Regexp.escape(locale)}/#{Regexp.escape(key)}\z}
    )
  end
end
