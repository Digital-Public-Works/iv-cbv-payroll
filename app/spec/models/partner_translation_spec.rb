require "rails_helper"

RSpec.describe PartnerTranslation, type: :model do
  let(:partner_config) { PartnerConfig.last }
  let(:cache) { ActiveSupport::Cache::MemoryStore.new }
  let(:translation_key) { "spec.partner_translation.cache_expiry" }
  # The same key ApplicationHelper#db_translation_for caches the value under
  let(:cache_key) { described_class.cache_key_for(partner_config.id, "en", translation_key) }

  before do
    allow(Rails).to receive(:cache).and_return(cache)
  end

  describe "cache expiry" do
    let!(:translation) do
      described_class.create!(partner_config: partner_config, locale: "en", key: translation_key, value: "Old text")
    end

    before { cache.write(cache_key, "Old text") }

    it "clears the cached lookup when the translation is updated" do
      translation.update!(value: "New text")

      expect(cache.exist?(cache_key)).to be(false)
    end

    it "clears the cached lookup when the translation is destroyed" do
      translation.destroy!

      expect(cache.exist?(cache_key)).to be(false)
    end
  end

  describe ".expire_cache_for_partner" do
    let(:partner_config_cache_key) { "partner_config/#{partner_config.partner_id}" }
    let(:other_partner_key) { described_class.cache_key_for(partner_config.id + 1000, "en", translation_key) }

    before do
      cache.write(cache_key, "Old text")
      cache.write(described_class.cache_key_for(partner_config.id, "es", "cbv.entries.show.checkbox"), "Texto viejo")
      cache.write(partner_config_cache_key, partner_config)
      cache.write(other_partner_key, "Another partner's text")
    end

    it "clears every cached translation and the cached config for the partner" do
      described_class.expire_cache_for_partner(partner_config)

      expect(cache.exist?(cache_key)).to be(false)
      expect(cache.exist?(described_class.cache_key_for(partner_config.id, "es", "cbv.entries.show.checkbox"))).to be(false)
      expect(cache.exist?(partner_config_cache_key)).to be(false)
    end

    it "leaves other partners' cached translations alone" do
      described_class.expire_cache_for_partner(partner_config)

      expect(cache.read(other_partner_key)).to eq("Another partner's text")
    end
  end
end
