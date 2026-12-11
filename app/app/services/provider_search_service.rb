class ProviderSearchService
  # We are blocking these employers because they constitute unearned
  # income, which our current state partner (LA) does not want us to report.
  # They're also returning data in a format that we don't expect, and since our
  # state partner doesn't even want us to report this data, we won't fix that
  # discrepancy at this time. We may reconsider later, especially as we add
  # more states.

  # item_000136007 - SSA
  # item_000042186 - Veterans Affairs
  # item_000023897 - Louisiana Workforce Commission, which administers Unemployment Insurance
  # item_000012092 - Disability
  # item_000033060 - Retirement
  BLOCKED_ARGYLE_EMPLOYERS = %w[item_000136007 item_000042186 item_000023897 item_000012092 item_000033060]

  # 0bab321e-64ea-4047-8d8a-44ba283f6cd8 - Social Security Administration - Retirement, Survivors, Disability benefits
  # 3f7b6ce9-6371-4bb8-8c2f-051c446dc55c - Veterans Affairs benefits
  BLOCKED_PINWHEEL_EMPLOYERS = %w[0bab321e-64ea-4047-8d8a-44ba283f6cd8 3f7b6ce9-6371-4bb8-8c2f-051c446dc55c]

  attr_reader :search_metrics

  def initialize(client_agency_id, providers: nil)
    @client_agency_id = client_agency_id
    @client_agency_config = site_config[client_agency_id]
    @providers = providers || @client_agency_config.supported_providers
    @search_metrics = {}
  end

  def search(query = "")
    argyle_promise = Concurrent::Promises.fulfilled_future([])
    pinwheel_promise = Concurrent::Promises.fulfilled_future([])

    if @providers.include?(:argyle)
      argyle_promise = Concurrent::Promises.future do
        argyle_service = Aggregators::Sdk::ArgyleService.new(@client_agency_config.argyle_environment)

        results =
          argyle_service.employer_search(query)
                        .fetch("results")
                        # only include employers that are mapped by argyle.
                        .select { |r| r["mapping_status"]&.downcase == "verified" }
                        .map    { |r| Aggregators::ResponseObjects::SearchResult.from_argyle(r) }

        filter_results(results, BLOCKED_ARGYLE_EMPLOYERS)
      rescue StandardError => e
        Rails.logger.error("Argyle search failed: #{e.message}")
        []
      end
    end

    if @providers.include?(:pinwheel)
      pinwheel_promise = Concurrent::Promises.future do
        pinwheel_service = Aggregators::Sdk::PinwheelService.new(@client_agency_config.pinwheel_environment)

        results = pinwheel_service.fetch_items(q: query, supported_jobs: %w[paystubs])["data"].map do |result|
          Aggregators::ResponseObjects::SearchResult.from_pinwheel(result)
        end

        filter_results(results, BLOCKED_PINWHEEL_EMPLOYERS)
      rescue StandardError => e
        Rails.logger.error("Pinwheel search failed: #{e.message}")
        []
      end
    end

    argyle_results, pinwheel_results = Concurrent::Promises.zip(argyle_promise, pinwheel_promise).value

    if @providers.include?(:argyle) && @providers.include?(:pinwheel)
      @search_metrics = calculate_metrics(argyle_results, pinwheel_results)
    end

    results = merge_results(argyle_results, pinwheel_results)
    set_only_provider_available_attribute(results, argyle_results, pinwheel_results)
    results
  end

  def set_only_provider_available_attribute(results, argyle_results, pinwheel_results)
    argyle_names = argyle_results.map { |r| normalize_name(r.name) }.to_set
    pinwheel_names = pinwheel_results.map { |r| normalize_name(r.name) }.to_set
    overlap_names = argyle_names & pinwheel_names

    results.each do |result|
      result.only_provider_available = overlap_names.exclude?(normalize_name(result.name))
    end
  end

  def merge_results(argyle_results, pinwheel_results)
    # Merge results preferring one provider based on client agency config when both are available
    percent_pinwheel = site_config[@client_agency_id]&.percent_pinwheel || 0

    # Group results by normalized name
    argyle_map = argyle_results.index_by { |r| normalize_name(r.name) }
    pinwheel_map = pinwheel_results.index_by { |r| normalize_name(r.name) }

    all_normalized_names = (argyle_map.keys + pinwheel_map.keys).uniq

    all_normalized_names.map do |name|
      if argyle_map.key?(name) && pinwheel_map.key?(name)
        # Coin flip based on percentages
        rand(1..100) <= percent_pinwheel ? pinwheel_map[name] : argyle_map[name]
      elsif argyle_map.key?(name)
        argyle_map[name]
      else
        pinwheel_map[name]
      end
    end
  end

  def calculate_metrics(argyle_results, pinwheel_results)
    argyle_names = argyle_results.map { |r| normalize_name(r.name) }.to_set
    pinwheel_names = pinwheel_results.map { |r| normalize_name(r.name) }.to_set

    {
      argyle_unique: (argyle_names - pinwheel_names).size,
      pinwheel_unique: (pinwheel_names - argyle_names).size,
      overlap: (argyle_names & pinwheel_names).size
    }
  end

  def filter_results(results, blocked_employers)
    results.select { |result| blocked_employers.exclude?(result.provider_options.provider_id) }
  end

  # TODO: this data should be loading from a config file instead of from hardcoded arrays within this file - see FFS-2661
  def top_aggregator_options(type)
    percent_pinwheel = site_config[@client_agency_id]&.percent_pinwheel || 0
    items = case type
            when "payroll"
              TOP_PROVIDERS
            when "employer"
              TOP_EMPLOYERS
            end

    return nil unless items

    results = Aggregators::ResponseObjects::SearchResult.from_aggregator_options(
      items,
      @providers,
      percent_pinwheel: percent_pinwheel
    )

    results
  end

  private

  def site_config
    ClientAgencyConfig.instance
  end

  def any_exact_matches?(results, original_query)
    results.any? { |result| normalize_name(result.name) == normalize_name(original_query) }
  end

  def normalize_name(name)
    # "Wal-Mart, LLC" => "walmartllc"
    name.downcase.gsub(/[^0-9a-z]+/, "")
  end

  TOP_PROVIDERS = [
    {
      name: "ADP",
      response_type: "platform",
      logo_url: "https://cdn.getpinwheel.com/assets/platforms/logos/search/adpPortal.svg",
      provider_ids: {
        pinwheel: "5becff90-1e35-450a-8995-13ac411e749b",
        argyle: "item_000026933"
      }
    },
    {
      name: "Workday",
      response_type: "platform",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1595950192/partner-logos/workday_platform.png",
      provider_ids: {
        pinwheel: "5965580e-380f-4b86-8a8a-7278c77f73cb",
        argyle: "item_000043816"
      }
    },
    {
      name: "UKG Pro",
      response_type: "platform",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1761652671/partner-logos/UKG%20Pro%20%28UltiPro%29.png",
      provider_ids: {
        argyle: "item_000041140",
        pinwheel: "a6512ce4-d9ca-4113-b732-39c363520a83"
      }
    },
    {
      name: "Paychex",
      response_type: "platform",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1713528637/partner-logos/Paychex%20Flex.png",
      provider_ids: {
        pinwheel: "9a4e213b-aeed-4cb2-aace-696bcd2b1e0d",
        argyle: "item_000029932"
      }
    },
    {
      name: "Paylocity",
      response_type: "platform",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1599658277/partner-logos/paylocity.png",
      provider_ids: {
        pinwheel: "913170d1-393c-4f35-8c23-df3133ce7529",
        argyle: "item_000029947"
      }
    },
    {
      name: "Paycom",
      response_type: "platform",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1605726518/partner-logos/paycom.png",
      provider_ids: {
        pinwheel: "3f812c04-ac83-495b-99ca-7ec7d56dc68b",
        argyle: "item_000029935"
      }
    },
    {
      name: "isolved",
      response_type: "platform",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1631708654/partner-logos/isolved_grouping.png",
      provider_ids: {
        argyle: "item_000020847",
        pinwheel: "3816f743-88ff-4a7e-b587-64aee6f4917f"
      }
    },
    {
      name: "Intuit QuickBooks",
      response_type: "platform",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1618406825/partner-logos/intuit_quickbooks.png",
      provider_ids: {
        argyle: "item_000020670",
        pinwheel: "3816f743-88ff-4a7e-b587-64aee6f4917f"
      }
    },
    {
      name: "Dayforce",
      response_type: "platform",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1734620893/partner-logos/dayforcehcm.png",
      provider_ids: {
        argyle: "item_000011368",
        pinwheel: "0c271780-fd19-43e0-a721-89228bb5fc5e"
      }
    },
    {
      name: "Gusto",
      response_type: "platform",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1594718493/partner-logos/gusto_platform.png",
      provider_ids: {
        argyle: "item_000017821",
        pinwheel: "4475fef1-018d-43b8-92cb-bd548f8fd278"
      }
    },
    {
      name: "UKG Ready",
      response_type: "platform",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1761574859/partner-logos/UKG%20Ready.png",
      provider_ids: {
        argyle: "item_000041131",
        pinwheel: "a6512ce4-d9ca-4113-b732-39c363520a83"
      }
    },
    {
      name: "Paycor",
      response_type: "platform",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1605726518/partner-logos/paycor.png",
      provider_ids: {
        pinwheel: "b0b655f8-4ae6-4d09-a60f-1df9a2a1fd16",
        argyle: "item_000029936"
      }
    }
  ]
  TOP_EMPLOYERS = [
    {
      name: "Amazon Flex",
      response_type: "employer",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1566985961/partner-logos/amazon_flex.png",
      provider_ids: {
        pinwheel: "eec356b5-9338-4c7c-ac95-b5fdb2213633",
        argyle: "item_000002104"
      }
    },
    {
      name: "DoorDash",
      response_type: "employer",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1739973927/partner-logos/doordash.png",
      provider_ids: {
        pinwheel: "737d833a-1b68-44f7-92ae-3808374cb459",
        argyle: "item_000012375"
      }
    },
    {
      name: "Uber Driver",
      response_type: "employer",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1730994902/partner-logos/Uber%20Driver.png",
      provider_ids: {
        pinwheel: "91063607-2b4a-4c8e-8045-a543f01b8b09",
        argyle: "item_000041078"
      }
    },
    {
      name: "Lyft Driver",
      response_type: "employer",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1742546027/partner-logos/Lyft%20Driver.png",
      provider_ids: {
        pinwheel: "70b2bed2-ada8-49ec-99c2-691cc7d28df6",
        argyle: "item_000024123"
      }
    },
    {
      name: "Instacart",
      response_type: "employer",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1713529256/partner-logos/Instacart%20Shopper.png",
      provider_ids: {
        pinwheel: "9f7ddcaf-cbc5-4bd2-b701-d40c67389eae",
        argyle: "item_000020392"
      }
    },
    {
      name: "TaskRabbit",
      response_type: "employer",
      logo_url: "https://res.cloudinary.com/argyle-media/image/upload/v1739960031/partner-logos/taskrabbit.png",
      provider_ids: {
        pinwheel: "adde7178-43cd-4cc6-8857-65dfc54a77e8",
        argyle: "item_000038249"
      }
    }
  ]
end
