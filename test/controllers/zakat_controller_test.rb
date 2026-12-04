require "test_helper"

class ZakatControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @family = @user.family
    set_preferences("preview_features_enabled" => true, "zakat_enabled" => true)
  end

  test "redirects users without preview access" do
    set_preferences("preview_features_enabled" => false)

    get zakat_url

    assert_redirected_to root_path
    assert_match(/preview/i, flash[:alert])
  end

  test "asks users who have not turned Zakat on to do so" do
    set_preferences("zakat_enabled" => false)

    get zakat_url

    assert_response :success
    assert_select "h1", text: I18n.t("zakat.show.title")
    assert_select "p", text: I18n.t("zakat.show.off.title")
    assert_select "a[href=?]", settings_preferences_path
    assert_select "#zakat-summary", count: 0
  end

  test "a family without an anniversary is shown the setup form" do
    @family.zakat_profile.update!(anniversary_date: nil)

    get zakat_url

    assert_response :success
    assert_select "#zakat-summary", text: /#{Regexp.escape(I18n.t("zakat.summary.not_set_up.title"))}/
    assert_select "form[action=?] input[name=?]", zakat_profile_path, "zakat_profile[anniversary_date]"
    assert_select "#zakat-calculation", count: 0
  end

  test "a family without a profile is shown the setup form" do
    @family.zakat_profile.destroy!

    get zakat_url

    assert_response :success
    assert_select "#zakat-summary", text: /#{Regexp.escape(I18n.t("zakat.summary.not_set_up.title"))}/
  end

  test "shows the estimate, how it was calculated and the monthly breakdown" do
    get zakat_url

    assert_response :success
    assert_select "#zakat-summary"
    assert_select "#zakat-calculation ol li", minimum: 5
    assert_select "#zakat-months [data-controller=multi-series-chart]"
    assert_select "#zakat-accounts form[action=?]", zakat_account_setting_path(accounts(:depository))
    assert_select "#zakat-prices form[action=?]", zakat_metal_prices_path
  end

  test "names the missing gold price" do
    @family.zakat_metal_prices.destroy_all

    get zakat_url

    assert_response :success
    assert_select "#zakat-summary", text: /#{Regexp.escape(I18n.t("zakat.summary.missing_price.title", metal: "gold"))}/
    assert_select "#zakat-months", count: 0
  end

  test "the nav shows Zakat only with preview access and Zakat turned on" do
    get zakat_url
    assert_select "a[href=?]", zakat_path, minimum: 1

    set_preferences("zakat_enabled" => false)
    get root_url
    assert_select "nav a[href=?]", zakat_path, count: 0
  end

  private
    def set_preferences(values)
      @user.update!(preferences: (@user.reload.preferences || {}).merge(values))
    end
end
