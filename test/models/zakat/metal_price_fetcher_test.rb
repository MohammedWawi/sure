require "test_helper"

class Zakat::MetalPriceFetcherTest < ActiveSupport::TestCase
  include ProviderTestHelper

  OUNCE = Zakat::MetalPriceFetcher::TROY_OUNCE_GRAMS

  setup do
    @family = families(:empty)
    @date = Date.new(2026, 3, 1)
    @provider = mock
    ExchangeRate.stubs(:provider).returns(@provider)
    ExchangeRate.stubs(:fallback_provider?).returns(false)
    Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new)
    @fetcher = Zakat::MetalPriceFetcher.new(@family, metal: :gold)
  end

  test "with no price in the table the provider's ounce quote is saved per gram" do
    @provider.expects(:fetch_exchange_rate).with(from: "XAU", to: "USD", date: @date).once.returns(quote(3_110.34768, @date))

    outcome = @fetcher.fetch(@date)

    assert outcome.saved?
    price = @family.zakat_metal_prices.sole
    assert_equal [ "gold", "USD", @date, "provider" ], [ price.metal, price.currency, price.date, price.source ]
    assert_in_delta 100, price.price_per_gram, 0.0001
    assert_equal price, outcome.price
  end

  test "a price already in the table is reused without asking the provider" do
    @family.zakat_metal_prices.create!(date: @date, metal: "gold", price_per_gram: 90, currency: "USD")
    @provider.expects(:fetch_exchange_rate).never

    outcome = @fetcher.fetch(@date)

    assert_equal :present, outcome.status
    assert_equal 90, outcome.price.price_per_gram
  end

  test "a second fetch for the same day asks nothing more" do
    @provider.expects(:fetch_exchange_rate).once.returns(quote(3_000, @date))

    assert @fetcher.fetch(@date).saved?
    assert_equal :present, @fetcher.fetch(@date).status
    assert_equal 1, @family.zakat_metal_prices.count
  end

  test "the provider's nearest trading day is kept, so the price covers the day asked for" do
    @provider.expects(:fetch_exchange_rate).returns(quote(3_000, @date - 2))

    outcome = @fetcher.fetch(@date)

    assert_equal @date - 2, outcome.date
    assert_equal @date - 2, @family.zakat_metal_prices.sole.date
    assert_equal :present, Zakat::MetalPriceFetcher.new(@family, metal: :gold).fetch(@date - 2).status
  end

  test "a quote dated after the day asked for is not used, so the day stays unpriced" do
    @provider.expects(:fetch_exchange_rate).with(from: "XAU", to: "USD", date: @date).returns(quote(3_110.34768, @date + 1))

    outcome = @fetcher.fetch(@date)

    assert_equal :unavailable, outcome.status
    assert outcome.retryable?
    assert_empty @family.zakat_metal_prices
  end

  test "a stored rate is used with the keyless fallback, without asking any provider" do
    ExchangeRate.stubs(:fallback_provider?).returns(true)
    ExchangeRate.create!(from_currency: "XAU", to_currency: "USD", date: @date, rate: 3_110.34768)
    @provider.expects(:fetch_exchange_rate).never

    outcome = @fetcher.fetch(@date)

    assert outcome.saved?
    price = @family.zakat_metal_prices.sole
    assert_equal [ @date, "provider" ], [ price.date, price.source ]
    assert_in_delta 100, price.price_per_gram, 0.0001
  end

  test "a stored rate dated after the day is not used" do
    ExchangeRate.stubs(:provider).returns(nil)
    ExchangeRate.create!(from_currency: "XAU", to_currency: "USD", date: @date + 1, rate: 3_110.34768)

    assert_equal :no_provider, @fetcher.fetch(@date).status
    assert_empty @family.zakat_metal_prices
  end

  test "a rate a sync already stored is used before the provider" do
    ExchangeRate.create!(from_currency: "XAU", to_currency: "USD", date: @date - 1, rate: 3_110.34768)
    @provider.expects(:fetch_exchange_rate).never

    outcome = @fetcher.fetch(@date)

    assert outcome.saved?
    assert_in_delta 100, outcome.price.price_per_gram, 0.0001
  end

  test "silver is quoted as XAG" do
    @provider.expects(:fetch_exchange_rate).with(from: "XAG", to: "USD", date: @date).returns(quote(31.1034768, @date))

    price = Zakat::MetalPriceFetcher.new(@family, metal: :silver).fetch(@date).price

    assert_equal "silver", price.metal
    assert_in_delta 1, price.price_per_gram, 0.0001
  end

  test "a provider error saves nothing, is remembered, and a forced retry asks again" do
    @provider.expects(:fetch_exchange_rate).twice.returns(provider_error_response(StandardError.new("no data")))

    assert_equal :unavailable, @fetcher.fetch(@date).status
    assert_equal :skipped, @fetcher.fetch(@date).status
    assert_equal :unavailable, @fetcher.fetch(@date, force: true).status
    assert_empty @family.zakat_metal_prices
  end

  test "a quote that is not above zero is treated as unavailable" do
    @provider.expects(:fetch_exchange_rate).returns(quote(0, @date))

    assert_equal :unavailable, @fetcher.fetch(@date).status
    assert_empty @family.zakat_metal_prices
  end

  test "the keyless fallback provider has no metals, so nothing is asked" do
    ExchangeRate.stubs(:fallback_provider?).returns(true)
    @provider.expects(:fetch_exchange_rate).never

    outcome = @fetcher.fetch(@date)

    assert_equal :no_provider, outcome.status
    assert_not outcome.retryable?
  end

  test "without any provider nothing is asked" do
    ExchangeRate.stubs(:provider).returns(nil)

    assert_equal :no_provider, @fetcher.fetch(@date).status
  end

  test "completing an assessment fetches the day it says is missing and returns the fresh result" do
    anniversary = Date.new(2025, 3, 1)
    @family.create_zakat_profile!(anniversary_date: anniversary)
    account = @family.accounts.create!(name: "Checking", accountable: Depository.new, balance: 0, currency: "USD")
    account.balances.create!(date: Date.new(2025, 1, 1), balance: 10_000, start_cash_balance: 10_000, currency: "USD")
    @provider.expects(:fetch_exchange_rate).with(from: "XAU", to: "USD", date: anniversary).once.returns(quote(3_110.34768, anniversary))

    assess = -> { Zakat::Assessment.new(@family, as_of: Date.new(2025, 12, 1)).result }
    result = @fetcher.complete(assess.call, &assess)

    assert_equal :hawl_incomplete, result.status
    assert_nil result.price_fetch
    assert_equal anniversary, @family.zakat_metal_prices.sole.date
  end

  test "a later quote never prices an earlier day of the year" do
    anniversary = Date.new(2025, 3, 1)
    @family.create_zakat_profile!(anniversary_date: anniversary)
    account = @family.accounts.create!(name: "Checking", accountable: Depository.new, balance: 0, currency: "USD")
    account.balances.create!(date: Date.new(2025, 1, 1), balance: 10_000, start_cash_balance: 10_000, currency: "USD")
    @provider.expects(:fetch_exchange_rate).with(from: "XAU", to: "USD", date: anniversary).once.returns(quote(3_110.34768, anniversary + 1))

    assess = -> { Zakat::Assessment.new(@family, as_of: Date.new(2025, 12, 1)).result }
    result = @fetcher.complete(assess.call, &assess)

    assert_equal :missing_price, result.status
    assert_equal [ :unavailable, anniversary ], [ result.price_fetch.status, result.price_fetch.date ]
    assert_empty @family.zakat_metal_prices
  end

  test "completing an assessment that cannot be priced carries the outcome for the page" do
    @family.create_zakat_profile!(anniversary_date: Date.new(2025, 3, 1))
    @provider.expects(:fetch_exchange_rate).once.returns(provider_error_response(StandardError.new("no data")))

    assess = -> { Zakat::Assessment.new(@family, as_of: Date.new(2025, 12, 1)).result }
    result = @fetcher.complete(assess.call, &assess)

    assert_equal :missing_price, result.status
    assert_equal :unavailable, result.price_fetch.status
    assert_equal Date.new(2025, 3, 1), result.price_fetch.date
  end

  private
    def quote(per_ounce, date)
      provider_success_response(Provider::ExchangeRateConcept::Rate.new(date: date, from: "XAU", to: "USD", rate: per_ounce))
    end
end
