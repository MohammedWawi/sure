require "test_helper"

class ZakatMetalPricesControllerTest < ActionDispatch::IntegrationTest
  include ProviderTestHelper

  setup do
    sign_in @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @family = @user.family
  end

  test "adds a manual price" do
    assert_difference -> { @family.zakat_metal_prices.count } do
      post zakat_metal_prices_url, params: { zakat_metal_price: { date: "2026-05-01", metal: "gold", price_per_gram: "120.5", currency: "USD" } }
    end

    assert_redirected_to zakat_path
    price = @family.zakat_metal_prices.order(:created_at).last
    assert_equal [ Date.new(2026, 5, 1), "gold", BigDecimal("120.5"), "manual" ], [ price.date, price.metal, price.price_per_gram, price.source ]
  end

  test "refuses a price of zero" do
    assert_no_difference -> { ZakatMetalPrice.count } do
      post zakat_metal_prices_url, params: { zakat_metal_price: { date: "2026-05-01", metal: "gold", price_per_gram: "0", currency: "USD" } }
    end

    assert flash[:alert].present?
  end

  test "retrying fetches the named price from the provider at once" do
    Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new)
    Rails.cache.write("zakat/metal_price_fetch_failed/#{@family.id}/silver/USD/2026-05-01", true)
    provider = mock
    ExchangeRate.stubs(:provider).returns(provider)
    ExchangeRate.stubs(:fallback_provider?).returns(false)
    provider.expects(:fetch_exchange_rate).with(from: "XAG", to: "USD", date: Date.new(2026, 5, 1))
            .returns(provider_success_response(Provider::ExchangeRateConcept::Rate.new(date: Date.new(2026, 5, 1), from: "XAG", to: "USD", rate: 31.1034768)))

    post fetch_zakat_metal_prices_url, params: { metal: "silver", date: "2026-05-01" }

    assert_redirected_to zakat_path
    assert_equal I18n.t("zakat_metal_prices.fetch.fetched", metal: "silver", date: shown_date), flash[:notice]
    price = @family.zakat_metal_prices.find_by!(metal: "silver", date: Date.new(2026, 5, 1))
    assert_equal "provider", price.source
    assert_in_delta 1, price.price_per_gram, 0.0001
  end

  test "retrying says when the provider still has no price" do
    provider = mock
    ExchangeRate.stubs(:provider).returns(provider)
    ExchangeRate.stubs(:fallback_provider?).returns(false)
    provider.expects(:fetch_exchange_rate).returns(provider_error_response(StandardError.new("no data")))

    assert_no_difference -> { ZakatMetalPrice.count } do
      post fetch_zakat_metal_prices_url, params: { metal: "gold", date: "2026-05-01" }
    end

    assert_redirected_to zakat_path
    assert_equal I18n.t("zakat_metal_prices.fetch.unavailable", metal: "gold", date: shown_date), flash[:alert]
  end

  test "retrying with an unknown metal or date is refused" do
    post fetch_zakat_metal_prices_url, params: { metal: "platinum", date: "2026-05-01" }
    assert_equal I18n.t("zakat_metal_prices.fetch.invalid"), flash[:alert]

    post fetch_zakat_metal_prices_url, params: { metal: "gold", date: "soon" }
    assert_equal I18n.t("zakat_metal_prices.fetch.invalid"), flash[:alert]
  end

  test "deletes one of the family's prices" do
    assert_difference -> { ZakatMetalPrice.count }, -1 do
      delete zakat_metal_price_url(zakat_metal_prices(:gold_january))
    end

    assert_redirected_to zakat_path
  end

  test "cannot delete another family's price" do
    other = families(:empty).zakat_metal_prices.create!(date: Date.new(2026, 1, 1), metal: "gold", price_per_gram: 100, currency: "USD")

    delete zakat_metal_price_url(other)

    assert_response :not_found
    assert ZakatMetalPrice.exists?(other.id)
  end

  private
    def shown_date
      Date.new(2026, 5, 1).strftime(@family.date_format)
    end
end
