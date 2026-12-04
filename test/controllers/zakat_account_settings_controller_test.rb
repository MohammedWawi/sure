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

  test "a member with full control changes how a shared account counts" do
    sign_in_member
    account = accounts(:depository)

    patch zakat_account_setting_url(account), params: { zakat_account_setting: { treatment: "exempt" } }

    assert_redirected_to zakat_path(anchor: "zakat-accounts")
    assert_equal "exempt", account.reload.zakat_account_setting.treatment
  end

  test "a read-only member cannot change how a shared account counts" do
    sign_in_member
    account = accounts(:credit_card)

    patch zakat_account_setting_url(account), params: { zakat_account_setting: { treatment: "exempt" } }

    assert_redirected_to zakat_path(anchor: "zakat-accounts")
    assert_equal I18n.t("accounts.not_authorized"), flash[:alert]
    assert_nil account.reload.zakat_account_setting
  end

  test "a member cannot change an account not shared with them" do
    sign_in_member

    patch zakat_account_setting_url(@account), params: { zakat_account_setting: { treatment: "exempt" } }

    assert_redirected_to zakat_path(anchor: "zakat-accounts")
    assert_nil @account.reload.zakat_account_setting
  end

  test "cannot change another family's account" do
    other = families(:empty).accounts.create!(name: "Other", accountable: Depository.new, balance: 0, currency: "USD")

    patch zakat_account_setting_url(other), params: { zakat_account_setting: { treatment: "exempt" } }

    assert_response :not_found
    assert_nil other.reload.zakat_account_setting
  end

  private
    def sign_in_member
      sign_in @user = users(:family_member)
      @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    end
end
