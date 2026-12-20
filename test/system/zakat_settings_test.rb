require "application_system_test_case"

class ZakatSettingsTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
    @user.create_zakat_setting!(enabled: true)
    sign_in @user
  end

  test "saves the hawl method independently of the chosen starting date" do
    visit settings_zakat_path
    day = Date.yesterday
    within("#zakat-hawl-start") do
      find("input[value=manual]").click
      find("input[type=date]").set(day)
      find("input[value=start_end]").click
      click_on I18n.t("settings.zakat.hawl_start.save")
    end
    assert_text I18n.t("settings.zakat.update.saved")
    assert_equal day, @user.reload.zakat_setting.hawl_start_on
    assert_equal "start_end", @user.zakat_setting.hawl_method

    visit settings_zakat_path
    within("#zakat-hawl-start") do
      assert_selector "input[value=start_end]:checked"
      find("input[value=continuous]").click
      click_on I18n.t("settings.zakat.hawl_start.save")
    end
    assert_text I18n.t("settings.zakat.update.saved")
    assert_equal day, @user.reload.zakat_setting.hawl_start_on
    assert_equal "continuous", @user.zakat_setting.hawl_method
  end

  test "moves an account between the counted and not-counted columns" do
    checking = accounts(:depository)
    card_id = ActionView::RecordIdentifier.dom_id(checking, :zakat)
    visit settings_zakat_path

    assert_selector "[data-zakat-board-target=column][data-counted=true] ##{card_id}"
    within("##{card_id}") { click_on I18n.t("settings.zakat.account_card.move.asset.false") }

    assert_selector "[data-zakat-board-target=column][data-counted=false] ##{card_id}"
    assert_not @user.zakat_account_choices.find_by!(account: checking).counted
  end

  test "drags an asset into the counted column" do
    home = accounts(:property)
    card_id = ActionView::RecordIdentifier.dom_id(home, :zakat)
    visit settings_zakat_path

    find("##{card_id}").drag_to(find("[data-zakat-board-target=column][data-counted=true]", match: :first))

    assert_selector "[data-zakat-board-target=column][data-counted=true] ##{card_id}"
    assert_selector "##{card_id} input[type=number]"
    assert @user.zakat_account_choices.find_by!(account: home).counted
  end
end
