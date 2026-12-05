require "application_system_test_case"

# The Zakat choices are saved from Settings → Preferences and come back after
# a fresh page load, through the full app rather than a request test.
class ZakatSettingsTest < ApplicationSystemTestCase
  setup do
    @user = users(:family_admin)
  end

  test "a user turns Zakat on, picks each choice, and finds them saved after reloading" do
    sign_in @user
    visit settings_preferences_path

    assert_no_selector "#user_zakat_calendar"
    toggle_zakat
    assert_selector "#user_zakat_calendar"
    assert @user.reload.zakat_enabled?

    choose_zakat_option :calendar, :solar
    choose_zakat_option :hawl_method, :hanafi
    choose_zakat_option :nisab_metal, :silver

    visit settings_preferences_path

    assert_equal "solar", find("#user_zakat_calendar").value
    assert_equal "hanafi", find("#user_zakat_hawl_method").value
    assert_equal "silver", find("#user_zakat_nisab_metal").value
    assert_text I18n.t("zakat.basis.nisab_metal.silver")
    assert_text I18n.t("zakat.basis.hawl_method.hanafi")
    assert_equal({ calendar: :solar, hawl_method: :hanafi, nisab_metal: :silver }, @user.reload.zakat_options)
  end

  test "turning Zakat off hides the choices but keeps them for next time" do
    @user.update!(preferences: (@user.preferences || {}).merge("zakat_enabled" => true, "zakat_calendar" => "solar"))
    sign_in @user
    visit settings_preferences_path

    toggle_zakat
    assert_no_selector "#user_zakat_calendar"

    toggle_zakat
    assert_equal "solar", find("#user_zakat_calendar").value
  end

  private
    # The row's outer label, the same click target as the preview-features row.
    def toggle_zakat
      find("label[for='user_zakat_enabled']", match: :first).click
    end

    # Each choice saves the form and reloads the page. The basis text is drawn
    # by the server from the saved choice, so seeing it means that reload has
    # finished; choosing the next option before then could be lost or undone
    # by the reload.
    def choose_zakat_option(option, value)
      find("#user_zakat_#{option}").select(I18n.t("settings.preferences.show.zakat.options.#{option}.#{value}"))
      assert_text I18n.t("zakat.basis.#{option}.#{value}")
      assert_equal value.to_s, find("#user_zakat_#{option}").value
      assert_equal value, @user.reload.zakat_options[option]
    end
end
