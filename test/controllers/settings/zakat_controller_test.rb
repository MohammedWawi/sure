require "test_helper"

class Settings::ZakatControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    sign_in @user = users(:family_admin)
  end

  test "offers to turn Zakat on, with no calculation choices until it is on" do
    get settings_zakat_path

    assert_response :success
    assert_select "input[name='zakat_setting[enabled]']"
    assert_select "select[name='zakat_setting[nisab_metal]']", count: 0
    assert_select "#zakat-accounts", count: 0
  end

  test "once on, shows every calculation choice and the account boards, apart from the results" do
    @user.create_zakat_setting!(enabled: true)

    get settings_zakat_path

    assert_response :success
    %w[nisab_metal year_type hawl_method zakat_base currency ownership_basis].each do |field|
      assert_select "select[name='zakat_setting[#{field}]']"
    end
    assert_select "#zakat-accounts [data-controller=zakat-board]", count: 2
    assert_select "[data-zakat-board-target=column][data-counted=true] ##{ActionView::RecordIdentifier.dom_id(accounts(:depository), :zakat)}"
    assert_select "[data-zakat-board-target=column][data-counted=false] ##{ActionView::RecordIdentifier.dom_id(accounts(:property), :zakat)}"
    assert_select "a[href=?]", zakat_path
  end

  test "saves the person's choices and recalculates" do
    @user.create_zakat_setting!(enabled: true)

    assert_enqueued_with(job: ZakatEvaluationJob, args: [ @user ]) do
      patch settings_zakat_path, params: { zakat_setting: { nisab_metal: "silver", year_type: "solar", hawl_method: "start_end", zakat_base: "minimum", currency: "EUR" } }
    end

    assert_redirected_to settings_zakat_path
    setting = @user.zakat_setting.reload
    assert_equal %w[silver solar start_end minimum EUR], [ setting.nisab_metal, setting.year_type, setting.hawl_method, setting.zakat_base, setting.currency ]
  end

  test "refuses an unknown choice" do
    @user.create_zakat_setting!(enabled: true)

    patch settings_zakat_path, params: { zakat_setting: { nisab_metal: "platinum" } }

    assert_response :unprocessable_entity
    assert_equal "gold", @user.zakat_setting.reload.nisab_metal
  end
end
