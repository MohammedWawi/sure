require "test_helper"

class ZakatAccountSettingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @account = accounts(:investment)
  end

  test "saves a treatment and percentage for an account" do
    patch zakat_account_setting_url(@account), params: { zakat_account_setting: { treatment: "investment_partial", zakatable_percent: "30" } }

    assert_redirected_to zakat_path(anchor: "zakat-accounts")
    setting = @account.reload.zakat_account_setting
    assert_equal [ "investment_partial", BigDecimal("30") ], [ setting.treatment, setting.zakatable_percent ]
  end

  test "a blank percentage goes back to the default" do
    @account.create_zakat_account_setting!(treatment: "investment_partial", zakatable_percent: 30)

    patch zakat_account_setting_url(@account), params: { zakat_account_setting: { treatment: "investment_partial", zakatable_percent: "" } }

    assert_nil @account.reload.zakat_account_setting.zakatable_percent
  end

  test "refuses a debt treatment on an asset" do
    patch zakat_account_setting_url(@account), params: { zakat_account_setting: { treatment: "debt_short_term" } }

    assert flash[:alert].present?
    assert_nil @account.reload.zakat_account_setting
  end

  test "cannot change another family's account" do
    other = families(:empty).accounts.create!(name: "Other", accountable: Depository.new, balance: 0, currency: "USD")

    patch zakat_account_setting_url(other), params: { zakat_account_setting: { treatment: "exempt" } }

    assert_response :not_found
    assert_nil other.reload.zakat_account_setting
  end
end
