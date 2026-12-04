require "test_helper"

class ZakatMetalPricesControllerTest < ActionDispatch::IntegrationTest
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
end
