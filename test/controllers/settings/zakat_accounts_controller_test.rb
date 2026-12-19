require "test_helper"

class Settings::ZakatAccountsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @user.create_zakat_setting!(enabled: true)
  end

  test "moves an account out of the counted column" do
    account = accounts(:depository)

    patch settings_zakat_account_path(account), params: { zakat_account_choice: { counted: "false" } }

    assert_redirected_to settings_zakat_path(anchor: "zakat-accounts")
    choice = @user.zakat_account_choices.find_by!(account: account)
    assert_not choice.counted
  end

  test "counts part of an asset that is not counted by default" do
    account = accounts(:property)

    patch settings_zakat_account_path(account), params: { zakat_account_choice: { counted: "true", percent: "12.55" } }

    choice = @user.zakat_account_choices.find_by!(account: account)
    assert choice.counted
    assert_equal BigDecimal("12.55"), choice.percent

    get settings_zakat_path
    input_id = ActionView::RecordIdentifier.dom_id(account, :zakat_percent)
    assert_select "input##{input_id}[value='12.55'][step='0.01']"
  end

  test "a percentage outside 0 to 100 is refused" do
    patch settings_zakat_account_path(accounts(:depository)), params: { zakat_account_choice: { percent: "140" } }

    assert_redirected_to settings_zakat_path(anchor: "zakat-accounts")
    assert_not @user.zakat_account_choices.exists?(account: accounts(:depository))
  end

  test "an account outside the person's board cannot be changed" do
    other = families(:empty).accounts.create!(name: "Not mine", owner: users(:josh), accountable: Depository.new, balance: 10, currency: "USD")

    patch settings_zakat_account_path(other), params: { zakat_account_choice: { counted: "false" } }

    assert_response :not_found
    assert_not ZakatAccountChoice.exists?(account: other)
  end
end
