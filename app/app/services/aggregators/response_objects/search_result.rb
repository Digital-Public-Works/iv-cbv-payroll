module Aggregators::ResponseObjects
  ProviderOptions = Struct.new(:response_type, :provider_id)
  SearchResult = Struct.new(:provider_name, :provider_options, :name, :logo_url, :only_provider_available, keyword_init: true) do
    def self.from_pinwheel(response_body)
      new(
        provider_name: :pinwheel,
        provider_options: ProviderOptions.new(
          response_type: response_body["response_type"],
          provider_id: response_body["id"]
        ),
        name: response_body["name"],
        logo_url: response_body["logo_url"],
        only_provider_available: true
      )
    end

    def self.from_argyle(response_body)
      new(
        provider_name: :argyle,
        provider_options: ProviderOptions.new(
          response_type: response_body["kind"],
          provider_id: response_body["id"]
        ),
        name: response_body["name"],
        logo_url: remove_argyle_letter_tile(response_body["logo_url"]),
        only_provider_available: true
      )
    end

    def self.from_aggregator_options(items, aggregator_config, percent_pinwheel: 0)
      tmp_items = items.map do |item|
        provider = determine_provider(item[:provider_ids], aggregator_config, percent_pinwheel: percent_pinwheel)

        new(
          provider_name: provider[:provider_name],
          provider_options: ProviderOptions.new(
            response_type: item[:response_type],
            provider_id: provider[:provider_id]
          ),
          name: item[:name],
          logo_url: item[:logo_url],
          only_provider_available: provider[:only_provider_available]
        )
      end
      tmp_items.select { |i| i.provider_options[:provider_id] != nil }
    end

    private

    def self.remove_argyle_letter_tile(url)
      url unless url.nil? || url.match?(/letter_[a-z]\.png$/i)
    end

    def self.determine_provider(provider_ids, aggregator_config, percent_pinwheel: 0)
      argyle_available = provider_ids[:argyle] && aggregator_config.include?(:argyle)
      pinwheel_available = provider_ids[:pinwheel] && aggregator_config.include?(:pinwheel)

      only_provider_available = !(argyle_available && pinwheel_available)

      if argyle_available && pinwheel_available
        if rand(1..100) <= percent_pinwheel
          { provider_name: :pinwheel, provider_id: provider_ids[:pinwheel], only_provider_available: only_provider_available }
        else
          { provider_name: :argyle, provider_id: provider_ids[:argyle], only_provider_available: only_provider_available }
        end
      elsif argyle_available
        { provider_name: :argyle, provider_id: provider_ids[:argyle], only_provider_available: only_provider_available }
      elsif pinwheel_available
        { provider_name: :pinwheel, provider_id: provider_ids[:pinwheel], only_provider_available: only_provider_available }
      else
        { provider_name: nil, provider_id: nil, only_provider_available: only_provider_available }
      end
    end
  end
end
