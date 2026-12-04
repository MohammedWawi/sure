require "test_helper"

class ZakatProfilesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true))
    @family = @user.family
  end

  test "updates the family's profile" do
    patch zakat_profile_url, params: { zakat_profile: { anniversary_date: "2026-04-10", jewelry_rule: "zakatable", debt_rule: "none" } }

    assert_redirected_to zakat_path
    profile = @family.zakat_profile.reload
    assert_equal [ Date.new(2026, 4, 10), "zakatable", "none" ], [ profile.anniversary_date, profile.jewelry_rule, profile.debt_rule ]
  end

  test "creates the profile when the family has none" do
    @family.zakat_profile.destroy!

    assert_difference -> { ZakatProfile.count } do
      patch zakat_profile_url, params: { zakat_profile: { anniversary_date: "2026-04-10" } }
    end

    assert_equal @family, ZakatProfile.order(:created_at).last.family
  end

  test "rejects an unknown rule" do
    patch zakat_profile_url, params: { zakat_profile: { debt_rule: "half" } }

    assert_redirected_to zakat_path
    assert flash[:alert].present?
    assert_equal "twelve_months", @family.zakat_profile.reload.debt_rule
  end

  test "only a family admin changes the family's settings" do
    sign_in member = users(:family_member)
    member.update!(preferences: (member.preferences || {}).merge("preview_features_enabled" => true))

    patch zakat_profile_url, params: { zakat_profile: { anniversary_date: "2026-04-10", debt_rule: "none" } }

    assert_redirected_to accounts_path
    assert_equal I18n.t("shared.require_admin"), flash[:alert]
    profile = @family.zakat_profile.reload
    assert_equal [ Date.new(2026, 3, 1), "twelve_months" ], [ profile.anniversary_date, profile.debt_rule ]
  end

  test "requires preview access" do
    @user.update!(preferences: @user.preferences.merge("preview_features_enabled" => false))

    patch zakat_profile_url, params: { zakat_profile: { debt_rule: "none" } }

    assert_redirected_to root_path
    assert_equal "twelve_months", @family.zakat_profile.reload.debt_rule
  end
end
