require "application_system_test_case"

class ZakatPageTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true, "zakat_enabled" => true))
  end

  test "a user sees the estimate and changes how an account counts" do
    sign_in @user
    visit zakat_path

    assert_selector "h1", text: I18n.t("zakat.show.title")
    assert_selector "#zakat-summary"
    assert_selector "#zakat-calculation li", minimum: 5

    account = accounts(:investment)
    within "#zakat_account_setting_#{account.id}" do
      find("select").select(I18n.t("zakat.treatments.investment_partial"))
    end

    assert_selector "input[name='zakat_account_setting[zakatable_percent]']"
    assert_equal "investment_partial", account.reload.zakat_account_setting.treatment
  end

  test "a user sets the anniversary and adds a gold price" do
    @user.family.zakat_profile.update!(anniversary_date: nil)
    @user.family.zakat_metal_prices.destroy_all
    sign_in @user
    visit zakat_path

    assert_text I18n.t("zakat.summary.not_set_up.title")

    within "#zakat-profile" do
      fill_in I18n.t("zakat.profile_form.anniversary_date"), with: Date.new(2026, 3, 1)
      click_on I18n.t("zakat.profile_form.save")
    end

    assert_text I18n.t("zakat.summary.missing_price.title", metal: "gold")

    within "#zakat-prices" do
      fill_in I18n.t("zakat.prices.date"), with: Date.new(2026, 1, 1)
      fill_in I18n.t("zakat.prices.price_per_gram"), with: "100"
      click_on I18n.t("zakat.prices.add")
    end

    assert_selector "#zakat-calculation"
    assert_no_text I18n.t("zakat.summary.missing_price.title", metal: "gold")
  end
end
