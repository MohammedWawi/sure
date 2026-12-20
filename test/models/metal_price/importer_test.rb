require "test_helper"

class MetalPrice::ImporterTest < ActiveSupport::TestCase
  include ProviderTestHelper

  setup do
    @provider = mock("metal price provider")
  end

  test "stores the provider's prices per gram" do
    @provider.expects(:fetch_metal_prices).with(metal: "gold", start_date: Date.new(2025, 12, 25), end_date: Date.new(2026, 1, 2))
      .returns(provider_success_response([ price("gold", Date.new(2026, 1, 1), 100), price("gold", Date.new(2026, 1, 2), 101) ]))

    assert_equal 2, import("gold", Date.new(2026, 1, 1), Date.new(2026, 1, 2))
    assert_equal({ Date.new(2026, 1, 1) => BigDecimal("100"), Date.new(2026, 1, 2) => BigDecimal("101") },
                 MetalPrice.series(metal: :gold, from: Date.new(2026, 1, 1), to: Date.new(2026, 1, 2)))
  end

  test "fills missing edges and gaps too long to carry forward" do
    MetalPrice.create!(metal: "silver", date: Date.new(2026, 1, 10), price_per_gram: 1)
    MetalPrice.create!(metal: "silver", date: Date.new(2026, 1, 20), price_per_gram: 1)

    @provider.expects(:fetch_metal_prices).with(metal: "silver", start_date: Date.new(2025, 12, 25), end_date: Date.new(2026, 1, 9)).returns(provider_success_response([]))
    @provider.expects(:fetch_metal_prices).with(metal: "silver", start_date: Date.new(2026, 1, 12), end_date: Date.new(2026, 1, 19)).returns(provider_success_response([]))
    # The range ends on Sunday the 25th. Friday the 23rd is the last daily close.
    @provider.expects(:fetch_metal_prices).with(metal: "silver", start_date: Date.new(2026, 1, 21), end_date: Date.new(2026, 1, 23)).returns(provider_success_response([]))

    import("silver", Date.new(2026, 1, 1), Date.new(2026, 1, 25))
  end

  test "asks no further back than the provider keeps history" do
    travel_to Date.new(2026, 12, 5) do
      @provider.stubs(:max_history_days).returns(30)
      @provider.expects(:fetch_metal_prices).with(metal: "gold", start_date: Date.new(2026, 11, 6), end_date: Date.new(2026, 12, 4))
        .returns(provider_success_response([]))

      import("gold", Date.new(2011, 1, 6), Date.new(2026, 12, 5))
    end
  end

  test "a cached close on the start date avoids any extra lookback" do
    friday = Date.new(2026, 1, 2)
    MetalPrice.create!(metal: "gold", date: friday, price_per_gram: 50)
    @provider.expects(:fetch_metal_prices).never
    assert_equal 0, import("gold", friday, friday + 2)
  end

  test "a provider failure stores nothing and is logged for support" do
    @provider.expects(:fetch_metal_prices).returns(provider_error_response(Provider::Error.new("rate limited")))

    assert_difference -> { DebugLogEntry.where(category: "metal_prices").count }, 1 do
      assert_equal 0, import("gold", Date.new(2026, 1, 1), Date.new(2026, 1, 2))
    end
    assert_equal 0, MetalPrice.count
  end

  test "without a provider nothing is imported" do
    assert_equal 0, MetalPrice::Importer.new(metal: "gold", start_date: Date.current, end_date: Date.current, provider: nil).import
  end

  test "Yahoo Finance converts COMEX dollars per troy ounce into dollars per gram" do
    yahoo = Provider::YahooFinance.new
    yahoo.expects(:fetch_security_prices).with(symbol: "GC=F", start_date: Date.new(2026, 1, 1), end_date: Date.new(2026, 1, 1))
      .returns(provider_success_response([ Provider::SecurityConcept::Price.new(symbol: "GC=F", date: Date.new(2026, 1, 1), price: 3110.34768, currency: "USD", exchange_operating_mic: nil) ]))

    prices = yahoo.fetch_metal_prices(metal: "gold", start_date: Date.new(2026, 1, 1), end_date: Date.new(2026, 1, 1)).data

    assert_equal BigDecimal("100"), prices.sole.price_per_gram
    assert_equal "gold", prices.sole.metal
  end

  test "the metal price concept is served by Yahoo Finance" do
    assert_kind_of Provider::YahooFinance, MetalPrice.provider
  end

  private
    def import(metal, from, to)
      MetalPrice::Importer.new(metal: metal, start_date: from, end_date: to, provider: @provider).import
    end

    def price(metal, date, per_gram)
      Provider::MetalPriceConcept::Price.new(metal: metal, date: date, price_per_gram: BigDecimal(per_gram.to_s), currency: "USD")
    end
end
