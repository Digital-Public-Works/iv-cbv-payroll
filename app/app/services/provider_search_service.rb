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

  # TODO: Address this after Pinwheel makes their gig webhooks work properly.
  # This maps the pinwheel ids to the start of the name in argyle for known gig platforms
  # so that argyle is preferred for all gigs if possible.
  PINWHEEL_GIG_PLATFORMS = {
    "91063607-2b4a-4c8e-8045-a543f01b8b09" => "uber",           # Uber (Driver)
    "cace440e-43f7-46b4-a937-063f7ed22b74" => "ubereats",       # Uber Eats (Driver)
    "70b2bed2-ada8-49ec-99c2-691cc7d28df6" => "lyft",           # Lyft (Driver)
    "737d833a-1b68-44f7-92ae-3808374cb459" => "doordash",       # DoorDash (Dasher)
    "d02a6913-f0b3-4cf3-acfa-a05fa0646261" => "grubhub",        # GrubHub (Driver)
    "9f7ddcaf-cbc5-4bd2-b701-d40c67389eae" => "instacart",      # Instacart (Full Service Shopper)
    "9869f779-2a40-4fb4-b160-aa1e108877f1" => "shipt",          # Shipt (Shopper)
    "260e05e5-2be9-43cc-95d6-36503223a327" => "shipt",          # Shipt
    "eec356b5-9338-4c7c-ac95-b5fdb2213633" => "amazonflex",     # Amazon Flex
    "449de44f-4734-481a-847f-4f2d38c2e4ec" => "sparkdriver",    # Spark (Driver)
    "552ed851-1dd1-4c6d-af0a-5fc5317296d3" => "postmates",      # Postmates (Fleet)
    "f5e466a5-b5cc-4895-8a17-002cfcdf1e1e" => "roadie",         # Roadie
    "07a17661-8f13-42b2-a0b7-8a0fe77cd2d8" => "waitr",          # Waitr
    "4628ea8a-484e-4eca-a44f-366be0b576a0" => "bitesquad",      # Bite Squad
    "a32be813-6833-4e52-8acb-a3ab872d3909" => "senpex",         # Senpex (Courier)
    "adde7178-43cd-4cc6-8857-65dfc54a77e8" => "taskrabbit",     # TaskRabbit
    "a486591f-35f5-4e7f-9108-4ef100ac13fd" => "thumbtack",      # Thumbtack, Inc.
    "5b2db392-791e-4dbc-a000-321a79d557ab" => "wonolo",         # Wonolo
    "f3f8918f-1c7f-467a-902e-b822b17049ea" => "carecom",        # Care.com
    "fbde1e28-6d6a-4a43-8233-4cd2834a90c2" => "etsy",           # Etsy
    "ca5689ab-5abf-442b-b23b-d13656877000" => "ebay",           # Ebay (Seller)
    "337624e6-3f15-4b9f-a44a-f7422901f6a5" => "poshmark",       # Poshmark (Seller)
    "2d84b13c-9bcb-4eed-9179-543a12812011" => "shopify",        # Shopify Store
    "a1e159fb-173b-4fee-993d-11dd7bf92eb1" => "stockx",         # StockX
    "ec2d0e05-dd2d-4497-a2ad-ca01effd50b9" => "goat",           # GOAT
    "622e199b-7ba0-448f-9610-5868dc755031" => "airbnb",         # Airbnb (Host)
    "ae2f33c5-58ac-4793-b8b9-74ec18ff19f1" => "twitch",         # Twitch
    "d33b6125-8366-46e7-b1de-f483602ce974" => "patreon",        # Patreon (Freelancer)
    "fcc2be7d-af09-4d2e-b938-f4ccd3de3fb4" => "onlyfans"        # OnlyFans
  }.freeze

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

    shown_pinwheel_results = drop_pinwheel_gigs_covered_by_argyle(pinwheel_results, argyle_results)
    results = merge_results(argyle_results, shown_pinwheel_results)
    # TODO: remove next line once we change the 'prefer argyle for gig' business rule
    set_only_provider_available_attribute(results, argyle_results, pinwheel_results)
    exact_matches_first(results, query)
  end

  # names that match the query (see exact_match?) go first, everything else keeps the providers' order
  def exact_matches_first(results, query)
    exact, rest = results.partition { |result| exact_match?(result, query) }
    exact + rest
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

  # Hide pinwheel gig platforms if covered by argyle
  def drop_pinwheel_gigs_covered_by_argyle(pinwheel_results, argyle_results)
    return pinwheel_results if argyle_results.empty?

    argyle_keys = argyle_results.map { |r| gig_match_key(r.name) }

    pinwheel_results.reject do |result|
      prefix = PINWHEEL_GIG_PLATFORMS[result.provider_options.provider_id]
      prefix && argyle_keys.any? { |key| key.start_with?(prefix) }
    end
  end

  # TODO: this data should be loading from a config file instead of from hardcoded arrays within this file - see FFS-2661
  def top_aggregator_options(type)
    # the popular employers tab is all gig platforms, which always go to Argyle when it's enabled
    percent_pinwheel = type == "employer" ? 0 : (site_config[@client_agency_id]&.percent_pinwheel || 0)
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

  # ranking only: ignores case, spaces and punctuation, so "walmart" matches "Wal-Mart"
  def exact_match?(result, query)
    key = ranking_key(query)
    key.present? && ranking_key(result.name) == key
  end

  def ranking_key(name)
    name.to_s.downcase.gsub(/[^[:alnum:]]/, "")
  end

  def normalize_name(name)
    # "Wal-Mart, LLC" => "wal-mart,llc"
    name.downcase.gsub(/\s+/, "")
  end

  def gig_match_key(name)
    name.to_s.downcase.gsub(/[^a-z0-9]/, "")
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
