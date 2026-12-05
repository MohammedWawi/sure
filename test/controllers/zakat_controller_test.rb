require "test_helper"

class ZakatControllerTest < ActionDispatch::IntegrationTest
  include ProviderTestHelper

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

  test "names the missing gold price when no provider quotes metals" do
    @family.zakat_metal_prices.destroy_all
    ExchangeRate.stubs(:fallback_provider?).returns(true)

    get zakat_url

    assert_response :success
    assert_select "#zakat-summary", text: /#{Regexp.escape(I18n.t("zakat.summary.missing_price.title", metal: "gold"))}/
    assert_select "#zakat-summary", text: /#{Regexp.escape(I18n.t("zakat.summary.price_fetch.no_provider", metal: "gold"))}/
    assert_select "form[action=?]", fetch_zakat_metal_prices_path, count: 0
    assert_select "#zakat-months", count: 0
  end

  test "fetches a missing gold price from the provider on the first visit and reuses it on the next" do
    @family.zakat_metal_prices.destroy_all
    year_start = Zakat::Assessment.new(@family, as_of: Date.current, **@user.zakat_options).year_start
    provider = stub_metal_provider
    provider.expects(:fetch_exchange_rate).with(from: "XAU", to: "USD", date: year_start).once
            .returns(provider_success_response(Provider::ExchangeRateConcept::Rate.new(date: year_start, from: "XAU", to: "USD", rate: 3_110.34768)))

    2.times { get zakat_url }

    assert_response :success
    assert_select "#zakat-summary", text: /#{Regexp.escape(I18n.t("zakat.summary.missing_price.title", metal: "gold"))}/, count: 0
    price = @family.reload.zakat_metal_prices.sole
    assert_equal [ "gold", "provider", year_start ], [ price.metal, price.source, price.date ]
    assert_in_delta 100, price.price_per_gram, 0.0001
    assert_select "#zakat-prices td", text: I18n.t("zakat.prices.sources.provider")
  end

  test "a price the provider cannot give is named, with a retry, and not asked for again on reload" do
    @family.zakat_metal_prices.destroy_all
    Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new)
    provider = stub_metal_provider
    provider.expects(:fetch_exchange_rate).once.returns(provider_error_response(StandardError.new("no data")))

    2.times { get zakat_url }

    assert_response :success
    assert_select "#zakat-summary", text: /#{Regexp.escape(I18n.t("zakat.summary.missing_price.title", metal: "gold"))}/
    assert_select "#zakat-summary form[action^=?]", fetch_zakat_metal_prices_path
    assert_select "#zakat-summary", text: /#{Regexp.escape(I18n.t("zakat.summary.price_fetch.retry"))}/
    assert_empty @family.reload.zakat_metal_prices
  end

  test "a member sees only the accounts they may see, and edits only those they control" do
    sign_in @user = users(:family_member)
    set_preferences("preview_features_enabled" => true, "zakat_enabled" => true)

    get zakat_url

    assert_response :success
    assert_select "#zakat-accounts form[action=?]", zakat_account_setting_path(accounts(:depository))
    assert_select "#zakat-accounts form[action=?]", zakat_account_setting_path(accounts(:credit_card)), count: 0
    assert_select "#zakat-accounts", text: /#{Regexp.escape(accounts(:credit_card).name)}/
    assert_select "#zakat-accounts", text: /#{Regexp.escape(accounts(:investment).name)}/, count: 0
    hidden = @family.accounts.where(status: "active").count - 2
    assert_select "#zakat-accounts", text: /#{Regexp.escape(I18n.t("zakat.accounts.hidden", count: hidden))}/
    assert_select "#zakat-profile input[name=?][disabled]", "zakat_profile[anniversary_date]"
    assert_select "#zakat-profile button[type=submit]", count: 0
    assert_select "#zakat-profile", text: /#{Regexp.escape(I18n.t("zakat.profile_form.admin_only"))}/
  end

  test "an admin edits every account they own and the family settings" do
    get zakat_url

    assert_select "#zakat-accounts form[action=?]", zakat_account_setting_path(accounts(:investment))
    assert_select "#zakat-profile button[type=submit]"
    assert_select "#zakat-accounts", text: /#{Regexp.escape(I18n.t("zakat.accounts.hidden.one", count: 1))}/, count: 0
  end

  test "the rules page renders RULES.md with an anchor for every rule" do
    get rules_zakat_url

    assert_response :success
    assert_select "h1", text: I18n.t("zakat.rules.title")
    Zakat::Rules::RULE_SECTIONS.each_value do |section|
      assert_select "[id=?]", section[:anchor], count: 1
    end
    assert_select "a[target=_blank][rel]", minimum: 1
  end

  test "every table in RULES.md renders as a table, not as raw Markdown" do
    tables = File.read(Rails.root.join(Zakat::Rules::RULES_DOC_PATH)).scan(/^\s*\| ---/).size

    get rules_zakat_url

    assert_select "table", count: tables
    assert_select "p", text: /\| ---/, count: 0
  end

  test "rule pills on the page link to the rules page" do
    get zakat_url

    assert_select "#zakat-calculation a[href=?]", rules_zakat_path(anchor: Zakat::Rules.rule(:nisab)[:anchor])
    assert_select "a[href=?]", rules_zakat_path, minimum: 1
  end

  test "the rules page is behind the preview gate" do
    set_preferences("preview_features_enabled" => false)

    get rules_zakat_url

    assert_redirected_to root_path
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

    def stub_metal_provider
      provider = mock
      ExchangeRate.stubs(:provider).returns(provider)
      ExchangeRate.stubs(:fallback_provider?).returns(false)
      provider
    end
end
