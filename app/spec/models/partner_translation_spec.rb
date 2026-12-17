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

    it "clears the cached lookup under any version, and leaves other keys alone" do
      versioned_key = described_class.cache_key_for(partner_config.id, "en", translation_key, version: partner_config.updated_at)
      other_key = described_class.cache_key_for(partner_config.id, "en", "#{translation_key}.other", version: partner_config.updated_at)
      cache.write(versioned_key, "Old text")
      cache.write(other_key, "Other text")

      translation.update!(value: "New text")

      expect(cache.exist?(versioned_key)).to be(false)
      expect(cache.read(other_key)).to eq("Other text")
    end
  end

  describe ".cache_key_for" do
    it "includes the partner config version to the microsecond when given" do
      version = Time.utc(2026, 12, 15, 10, 30, 0, 123_456)

      expect(described_class.cache_key_for(7, "en", "a.b", version: version))
        .to eq("partner_translation/7/20261215103000123456/en/a.b")
    end

    it "gives a different key once the version moves, so old entries are no longer read" do
      before = described_class.cache_key_for(7, "en", "a.b", version: Time.utc(2026, 12, 15, 10, 30, 0, 1))
      after = described_class.cache_key_for(7, "en", "a.b", version: Time.utc(2026, 12, 15, 10, 30, 0, 2))

      expect(after).not_to eq(before)
    end
  end
end
