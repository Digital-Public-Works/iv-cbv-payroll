require 'rails_helper'

RSpec.describe ProviderSearchService, type: :service do
  include PinwheelApiHelper
  include ArgyleApiHelper

  let(:service) { described_class.new("sandbox", providers: providers) }
  let(:providers) { nil }
  let(:client_agency_config) { instance_double(ClientAgencyConfig::ClientAgency, argyle_enabled: true, pinwheel_enabled: true, argyle_environment: "sandbox", pinwheel_environment: "sandbox", supported_providers: %i[argyle pinwheel], percent_pinwheel: 0, percent_argyle: 100) }

  before do
    allow(ClientAgencyConfig.instance).to receive(:[]).with("sandbox").and_return(client_agency_config)
  end

  describe "#search" do
    before do
      pinwheel_stub_request_items_response
      argyle_stub_request_employer_search_response("bob")
    end

    it "returns results with correct structure" do
      results = service.search("test")
      result = results.first

      expect(result).to have_attributes(
        provider_name: :argyle,
        provider_options: have_attributes(response_type: a_kind_of(String), provider_id: a_kind_of(String)),
        name: a_kind_of(String),
        logo_url: a_kind_of(String),
        only_provider_available: true
      )
    end

    context "when there is no exact match for the query in Argyle" do
      let(:query) do
        # This value is not exactly present in either the Argyle nor Pinwheel
        # request stubs.
        "Some Other Company, LLC"
      end

      it "does not return unmapped employers" do
        results = service.search(query)
        # there are 8 records in the json source file, 3 of which are unmapped
        expect(results.count { |r| r.provider_name == :argyle }).to eq(5)
      end

      it "merges Pinwheel results when there are no Pinwheel exact matches" do
        results = service.search(query)
        # Before it would have 0 pinwheel results. Now it should have all pinwheel results
        # because they are not in argyle results.
        # Pinwheel stub returns 2 items in its default stub.
        expect(results.count { |r| r.provider_name == :pinwheel }).to eq(2)
        expect(results.count { |r| r.provider_name == :argyle }).to eq(5)
      end
    end

    context "when there is an exact match in Argyle" do
      let(:query) do
        # This value is exactly present *Argyle's* request stub, but not
        # Pinwheel's.
        "Walgreens"
      end

      it "queries both Pinwheel and Argyle" do
        expect_any_instance_of(Aggregators::Sdk::PinwheelService)
          .to receive(:fetch_items).and_call_original

        results = service.search(query)
        expect(results.any? { |r| r.provider_name == :pinwheel }).to be true
        expect(results.any? { |r| r.provider_name == :argyle }).to be true
      end
    end

    it 'merges results preferring argyle results when both are present' do
      # pinwheel_stub_request_items_response has "Acme Payroll" and "Acme Corp"
      # Using "bob" which is a valid fixture folder for argyle stub helper.
      argyle_stub_request_employer_search_response("bob")

      results = service.search("bob")

      argyle_names = results.select { |r| r.provider_name == :argyle }.map { |r| service.send(:normalize_name, r.name) }
      pinwheel_results = results.select { |r| r.provider_name == :pinwheel }

      pinwheel_results.each do |pr|
        expect(argyle_names).not_to include(service.send(:normalize_name, pr.name))
      end
    end

    # Stubbed order: Argyle's Walgreens, AllianceRx Walgreens Prime, Greens Group, Mr Greens,
    # Evergreens, then Pinwheel's Acme Payroll, Lumon.
    describe "exact matches first" do
      let(:names) { service.search(query).map(&:name) }

      context "when the query names a result that isn't first" do
        let(:query) { "Mr Greens" }

        it "moves it to the top and keeps the others in order" do
          expect(names).to eq([ "Mr Greens", "Walgreens", "AllianceRx Walgreens Prime", "Greens Group", "Evergreens", "Acme Payroll", "Lumon" ])
        end
      end

      context "when the query differs only in case and spacing" do
        let(:query) { "  mrgreens " }

        it "still counts as an exact match" do
          expect(names.first).to eq("Mr Greens")
        end
      end

      context "when the exact match comes from Pinwheel" do
        let(:query) { "lumon" }

        it "moves it above the Argyle results" do
          expect(names).to eq([ "Lumon", "Walgreens", "AllianceRx Walgreens Prime", "Greens Group", "Mr Greens", "Evergreens", "Acme Payroll" ])
        end
      end

      context "when the query is only part of a name" do
        let(:query) { "Greens" }

        it "leaves the providers' order alone" do
          expect(names).to eq([ "Walgreens", "AllianceRx Walgreens Prime", "Greens Group", "Mr Greens", "Evergreens", "Acme Payroll", "Lumon" ])
        end
      end

      context "when the query differs only in punctuation" do
        let(:query) { "Mr. Greens!" }

        it "still counts as an exact match" do
          expect(names.first).to eq("Mr Greens")
        end
      end

      context "when the query is only punctuation" do
        let(:query) { "--" }

        it "matches nothing" do
          expect(names.first).to eq("Walgreens")
        end
      end
    end

    it 'calculates search metrics when both providers are enabled' do
      service.search("test")
      metrics = service.search_metrics
      expect(metrics).to have_key(:argyle_unique)
      expect(metrics).to have_key(:pinwheel_unique)
      expect(metrics).to have_key(:overlap)
    end

    describe "coin flip and only_provider_available logic" do
      let(:query) { "Walgreens" }

      before do
        # argyle_stub_request_employer_search_response("bob") returns "Walgreens"
        # we stub pinwheel to also return "Walgreens"
        argyle_stub_request_employer_search_response("bob")
        stub_request(:get, /#{Aggregators::Sdk::PinwheelService::ITEMS_ENDPOINT}/)
          .to_return(
            status: 200,
            body: {
              data: [
                { id: "pw-123", name: "Walgreens", response_type: "employer", logo_url: "http://example.com/logo.png" }
              ]
            }.to_json,
            headers: { content_type: 'application/json;charset=UTF-8' }
          )
      end

      it "sets only_provider_available to false for overlapping results" do
        results = service.search(query)
        walgreens = results.find { |r| r.name == "Walgreens" }
        expect(walgreens.only_provider_available).to be false
      end

      it "prefers Pinwheel when percent_pinwheel is 100" do
        allow(client_agency_config).to receive(:percent_pinwheel).and_return(100)
        results = service.search(query)
        walgreens = results.find { |r| r.name == "Walgreens" }
        expect(walgreens.provider_name).to eq(:pinwheel)
      end

      it "prefers Argyle when percent_pinwheel is 0" do
        allow(client_agency_config).to receive(:percent_pinwheel).and_return(0)
        results = service.search(query)
        walgreens = results.find { |r| r.name == "Walgreens" }
        expect(walgreens.provider_name).to eq(:argyle)
      end

      it "performs a coin flip when percent_pinwheel is 50" do
        allow(client_agency_config).to receive(:percent_pinwheel).and_return(50)

        # Test Argyle win
        allow(service).to receive(:rand).with(1..100).and_return(51)
        results = service.search(query)
        expect(results.find { |r| r.name == "Walgreens" }.provider_name).to eq(:argyle)

        # Test Pinwheel win
        allow(service).to receive(:rand).with(1..100).and_return(50)
        results = service.search(query)
        expect(results.find { |r| r.name == "Walgreens" }.provider_name).to eq(:pinwheel)
      end
    end

    describe "gig platforms prefer Argyle" do
      let(:uber_pinwheel_id) { "91063607-2b4a-4c8e-8045-a543f01b8b09" }
      let(:argyle_results) { [ { id: "item_000041078", name: "Uber Driver", kind: "gig", logo_url: nil, mapping_status: "verified" } ] }

      before do
        stub_request(:get, /#{Aggregators::Sdk::ArgyleService::EMPLOYER_SEARCH_ENDPOINT}/)
          .to_return(status: 200, body: { results: argyle_results }.to_json, headers: { content_type: "application/json;charset=UTF-8" })
        stub_request(:get, /#{Aggregators::Sdk::PinwheelService::ITEMS_ENDPOINT}/)
          .to_return(
            status: 200,
            body: {
              data: [
                { id: uber_pinwheel_id, name: "Uber (Driver)", response_type: "employer", logo_url: nil },
                { id: "pw-not-gig", name: "Clark Nuber PS", response_type: "employer", logo_url: nil }
              ]
            }.to_json,
            headers: { content_type: "application/json;charset=UTF-8" }
          )
      end

      it "hides the Pinwheel listing when Argyle has the same gig platform" do
        results = service.search("uber")

        expect(results.map { |r| [ r.provider_name, r.name ] }).to contain_exactly(
          [ :argyle, "Uber Driver" ],
          [ :pinwheel, "Clark Nuber PS" ]
        )
      end

      context "when both providers name the gig platform identically" do
        let(:argyle_results) { [ { id: "item_000038249", name: "TaskRabbit", kind: "gig", logo_url: nil, mapping_status: "verified" } ] }

        before do
          stub_request(:get, /#{Aggregators::Sdk::PinwheelService::ITEMS_ENDPOINT}/)
            .to_return(
              status: 200,
              body: { data: [ { id: "adde7178-43cd-4cc6-8857-65dfc54a77e8", name: "TaskRabbit", response_type: "employer", logo_url: nil } ] }.to_json,
              headers: { content_type: "application/json;charset=UTF-8" }
            )
        end

        it "shows Argyle but still reports that both providers have it" do
          results = service.search("taskrabbit")

          expect(results.length).to eq(1)
          expect(results.first).to have_attributes(provider_name: :argyle, only_provider_available: false)
        end
      end

      context "when the same search also has a non-gig employer in both providers" do
        let(:argyle_results) do
          [
            { id: "item_000041078", name: "Uber Driver", kind: "gig", logo_url: nil, mapping_status: "verified" },
            { id: "item_walgreens", name: "Walgreens", kind: "employer", logo_url: nil, mapping_status: "verified" }
          ]
        end

        before do
          stub_request(:get, /#{Aggregators::Sdk::PinwheelService::ITEMS_ENDPOINT}/)
            .to_return(
              status: 200,
              body: {
                data: [
                  { id: uber_pinwheel_id, name: "Uber (Driver)", response_type: "employer", logo_url: nil },
                  { id: "pw-walgreens", name: "Walgreens", response_type: "employer", logo_url: nil }
                ]
              }.to_json,
              headers: { content_type: "application/json;charset=UTF-8" }
            )
        end

        it "still applies percent_pinwheel to the non-gig employer" do
          allow(client_agency_config).to receive(:percent_pinwheel).and_return(100)

          results = service.search("u").to_h { |r| [ r.name, r.provider_name ] }

          expect(results).to eq("Uber Driver" => :argyle, "Walgreens" => :pinwheel)
        end

        it "sends the non-gig employer to Argyle when percent_pinwheel is 0" do
          allow(client_agency_config).to receive(:percent_pinwheel).and_return(0)

          results = service.search("u").to_h { |r| [ r.name, r.provider_name ] }

          expect(results).to eq("Uber Driver" => :argyle, "Walgreens" => :argyle)
        end
      end

      it "hides it even when percent_pinwheel is 100" do
        allow(client_agency_config).to receive(:percent_pinwheel).and_return(100)

        expect(service.search("uber").map(&:name)).not_to include("Uber (Driver)")
      end

      [ 0, 50, 100 ].each do |percent|
        context "with every listed gig platform and percent_pinwheel at #{percent}" do
          described_class::PINWHEEL_GIG_PLATFORMS.each do |pinwheel_id, prefix|
            context "for #{prefix} (#{pinwheel_id})" do
              let(:argyle_results) { [ { id: "item_#{prefix}", name: "#{prefix.capitalize} Driver", kind: "gig", logo_url: nil, mapping_status: "verified" } ] }

              before do
                allow(client_agency_config).to receive(:percent_pinwheel).and_return(percent)
                stub_request(:get, /#{Aggregators::Sdk::PinwheelService::ITEMS_ENDPOINT}/)
                  .to_return(
                    status: 200,
                    body: { data: [ { id: pinwheel_id, name: "#{prefix.capitalize} Driver", response_type: "employer", logo_url: nil } ] }.to_json,
                    headers: { content_type: "application/json;charset=UTF-8" }
                  )
              end

              it "always goes to Argyle" do
                # same name on both sides, so without the gig rule merge_results would coin-flip
                results = service.search(prefix)

                expect(results.map(&:provider_name)).to eq([ :argyle ])
              end
            end
          end
        end
      end

      context "when Argyle doesn't return the gig platform" do
        let(:argyle_results) { [ { id: "item_1", name: "Walgreens", kind: "employer", logo_url: nil, mapping_status: "verified" } ] }

        it "keeps the Pinwheel listing" do
          expect(service.search("uber").map(&:name)).to include("Uber (Driver)")
        end
      end

      context "when Argyle is not enabled" do
        let(:providers) { %i[pinwheel] }

        it "keeps the Pinwheel listing" do
          expect(service.search("uber").map(&:name)).to include("Uber (Driver)")
        end
      end
    end

    context "when only argyle is enabled in partner config" do
      let(:client_agency_config) { instance_double(ClientAgencyConfig::ClientAgency, argyle_enabled: true, pinwheel_enabled: false, argyle_environment: "sandbox", pinwheel_environment: "sandbox", supported_providers: [ :argyle ], percent_pinwheel: 0, percent_argyle: 100) }

      it "returns results from argyle even if pinwheel is in supported_providers" do
        results = service.search("test")
        expect(results.all? { |r| r.provider_name == :argyle }).to be true
      end
    end

    context "when only pinwheel is enabled in partner config" do
      let(:client_agency_config) { instance_double(ClientAgencyConfig::ClientAgency, argyle_enabled: false, pinwheel_enabled: true, argyle_environment: "sandbox", pinwheel_environment: "sandbox", supported_providers: [ :pinwheel ], percent_pinwheel: 100, percent_argyle: 0) }

      it "returns results from pinwheel even if argyle is in supported_providers" do
        # We need to make sure search doesn't find exact match in argyle if it's disabled
        # but here argyle is disabled so it won't even be called.
        results = service.search("test")
        expect(results.all? { |r| r.provider_name == :pinwheel }).to be true
      end
    end
  end

  describe "#exact_match?" do
    let(:result) { instance_double(Aggregators::ResponseObjects::SearchResult, name: "Wal-Mart, LLC") }

    it "ignores case, spaces and punctuation" do
      expect(service.send(:exact_match?, result, "WALMART llc")).to be true
    end

    it "keeps letters outside a-z" do
      cafe = instance_double(Aggregators::ResponseObjects::SearchResult, name: "Café Rio")
      expect(service.send(:exact_match?, cafe, "cafe rio")).to be false
      expect(service.send(:exact_match?, cafe, "café-rio")).to be true
    end

    it "does not match on a prefix" do
      expect(service.send(:exact_match?, result, "walmart")).to be false
    end

    it "leaves normalize_name alone, so walmart and wal-mart stay separate when merging providers" do
      expect(service.send(:normalize_name, "walmart")).not_to eq(service.send(:normalize_name, "wal-mart"))
    end
  end

  describe "#normalize_name" do
    it "removes spaces" do
      expect(service.send(:normalize_name, "Wal Mart")).to eq("walmart")
    end

    it "keeps hyphens" do
      expect(service.send(:normalize_name, "Wal-Mart")).to eq("wal-mart")
    end

    it "keeps other special characters except spaces" do
      expect(service.send(:normalize_name, "Wal-Mart, LLC")).to eq("wal-mart,llc")
    end

    it "downcases the name" do
      expect(service.send(:normalize_name, "WALMART")).to eq("walmart")
    end

    it "distinguishes between walmart and wal-mart" do
      expect(service.send(:normalize_name, "walmart")).not_to eq(service.send(:normalize_name, "wal-mart"))
    end
  end

  # # TODO: These test would be more effective once the top providers are being loaded from config so we could create
  # # a config that sets up specific test cases around having pinwheel/argyle/both ids
  describe '#top_aggregator_options' do
    it 'returns items for argyle (when both are configured)' do
      results = service.top_aggregator_options("payroll")
      first_result = results.first

      expect(first_result).to have_attributes(
        provider_name: :argyle,
        provider_options: have_attributes(response_type: a_kind_of(String), provider_id: a_kind_of(String)),
        name: a_kind_of(String),
        logo_url: a_kind_of(String)
      )
    end

    describe "coin flip and only_provider_available logic" do
      # ADP is typically a provider that has both Argyle and Pinwheel IDs in top providers
      let(:adp_name) { "ADP" }

      it "sets only_provider_available to false for providers with both IDs" do
        results = service.top_aggregator_options("payroll")
        adp = results.find { |r| r.name == adp_name }
        expect(adp.only_provider_available).to be false if adp
      end

      it "prefers Pinwheel when percent_pinwheel is 100" do
        allow(client_agency_config).to receive(:percent_pinwheel).and_return(100)
        results = service.top_aggregator_options("payroll")
        adp = results.find { |r| r.name == adp_name }
        expect(adp.provider_name).to eq(:pinwheel) if adp
      end

      it "prefers Argyle when percent_pinwheel is 0" do
        allow(client_agency_config).to receive(:percent_pinwheel).and_return(0)
        results = service.top_aggregator_options("payroll")
        adp = results.find { |r| r.name == adp_name }
        expect(adp.provider_name).to eq(:argyle) if adp
      end

      it "performs a coin flip when percent_pinwheel is 50" do
        allow(client_agency_config).to receive(:percent_pinwheel).and_return(50)

        # We need to stub rand in SearchResult since it's called there
        # Test Argyle win
        allow(Aggregators::ResponseObjects::SearchResult).to receive(:rand).with(1..100).and_return(51)
        results = service.top_aggregator_options("payroll")
        adp = results.find { |r| r.name == adp_name }
        expect(adp.provider_name).to eq(:argyle) if adp

        # Test Pinwheel win
        allow(Aggregators::ResponseObjects::SearchResult).to receive(:rand).with(1..100).and_return(50)
        results = service.top_aggregator_options("payroll")
        adp = results.find { |r| r.name == adp_name }
        expect(adp.provider_name).to eq(:pinwheel) if adp
      end
    end

    describe "popular payroll providers (not gig)" do
      it "has no gig platforms among the tiles" do
        pinwheel_ids = described_class::TOP_PROVIDERS.map { |p| p[:provider_ids][:pinwheel] }

        expect(pinwheel_ids & described_class::PINWHEEL_GIG_PLATFORMS.keys).to be_empty
      end

      it "sends every two-provider tile to Pinwheel when percent_pinwheel is 100" do
        allow(client_agency_config).to receive(:percent_pinwheel).and_return(100)

        results = service.top_aggregator_options("payroll")

        expect(results.length).to eq(12)
        expect(results.map(&:provider_name).uniq).to eq([ :pinwheel ])
      end

      it "sends every two-provider tile to Argyle when percent_pinwheel is 0" do
        allow(client_agency_config).to receive(:percent_pinwheel).and_return(0)

        expect(service.top_aggregator_options("payroll").map(&:provider_name).uniq).to eq([ :argyle ])
      end

      it "coin-flips each tile against percent_pinwheel" do
        allow(client_agency_config).to receive(:percent_pinwheel).and_return(30)
        allow(Aggregators::ResponseObjects::SearchResult).to receive(:rand).with(1..100).and_return(30, 31)

        providers = service.top_aggregator_options("payroll").map(&:provider_name)

        expect(providers.first(2)).to eq([ :pinwheel, :argyle ])
      end
    end

    describe "popular employers (gig platforms)" do
      [ 0, 50, 100 ].each do |percent|
        it "uses Argyle for every tile when percent_pinwheel is #{percent}" do
          allow(client_agency_config).to receive(:percent_pinwheel).and_return(percent)

          results = service.top_aggregator_options("employer")

          expect(results.length).to eq(described_class::TOP_EMPLOYERS.length)
          expect(results.map(&:provider_name).uniq).to eq([ :argyle ])
        end
      end

      it "lists every tile's Pinwheel ID as a gig platform" do
        pinwheel_ids = described_class::TOP_EMPLOYERS.map { |p| p[:provider_ids][:pinwheel] }

        expect(pinwheel_ids - described_class::PINWHEEL_GIG_PLATFORMS.keys).to be_empty
      end

      context "when only pinwheel is enabled" do
        let(:providers) { %i[pinwheel] }

        it "falls back to Pinwheel" do
          results = service.top_aggregator_options("employer")

          expect(results.map(&:provider_name).uniq).to eq([ :pinwheel ])
        end
      end
    end

    context "when only argyle is enabled" do
      let(:providers) { %i[argyle] }

      it 'returns argyle payroll providers when argyle is configured' do
        results = service.top_aggregator_options("payroll")
        first_result = results.first

        expect(first_result).to have_attributes(
          provider_name: :argyle,
          provider_options: have_attributes(response_type: a_kind_of(String), provider_id: a_kind_of(String)),
          name: a_kind_of(String),
          logo_url: a_kind_of(String)
        )
      end

      it 'returns 12 top payroll providers' do
        results = service.top_aggregator_options("payroll")
        expect(results.length).to eq(12)
      end
    end
  end
end
