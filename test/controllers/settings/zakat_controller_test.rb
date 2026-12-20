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
    assert_select "a[href=?]", rules_settings_zakat_path
  end

  test "the rules explain both methods without enabling Zakat or starting a calculation" do
    assert_no_enqueued_jobs(only: ZakatEvaluationJob) { get rules_settings_zakat_path }
    assert_response :success
    assert_select "main a[href=?]", settings_zakat_path
    assert_select "main details summary", minimum: 4
    assert_select "main", text: /85 g.*595 g.*2\.5%.*2\.577%/m
    assert_select "main p", text: /Maliki.*Shafi.i.*Hanbali.*throughout/
    assert_select "main p", text: /Hanafi.*start and end/
    assert_select "main p", text: /tabular Hijri.*moon sightings/i
    assert_select "main p", text: /lowest.*simplified estimate/i
    assert_select "main p", text: /preview beside nisab/, count: 0
    refute @user.reload.zakat_enabled?
  end

  test "once on, shows every calculation choice and the account boards, apart from the results" do
    @user.create_zakat_setting!(enabled: true)

    get settings_zakat_path

    assert_response :success
    %w[nisab_metal year_type zakat_base currency ownership_basis].each do |field|
      assert_select "select[name='zakat_setting[#{field}]']"
    end
    assert_select "#zakat-hawl-start input[type=radio][name='zakat_setting[hawl_method]']", count: 2
    assert_select "#zakat-hawl-start input[value=continuous][checked]"
    assert_select "#zakat-hawl-start label", text: /Continuously.*Maliki.*Shafi.i.*Hanbali/
    assert_select "#zakat-hawl-start label", text: /At the start and end.*Hanafi/
    assert_select "#zakat-accounts [data-controller=zakat-board]", count: 2
    assert_select "[data-zakat-board-target=column][data-counted=true] ##{ActionView::RecordIdentifier.dom_id(accounts(:depository), :zakat)}"
    assert_select "[data-zakat-board-target=column][data-counted=false] ##{ActionView::RecordIdentifier.dom_id(accounts(:property), :zakat)}"
    assert_select "a[href=?]", zakat_path
    assert_select "a[href=?]", rules_settings_zakat_path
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

  test "a member can choose a start, edit other settings and switch back to automatic" do
    setting = @user.create_zakat_setting!(enabled: true)
    chosen = 1.month.ago.to_date
    get settings_zakat_path
    assert_select "#zakat-hawl-start input[value=automatic][checked]"
    assert_select "input[type=date][max=?]", Date.current.iso8601

    assert_enqueued_with(job: ZakatEvaluationJob, args: [ @user ]) do
      patch settings_zakat_path, params: { zakat_setting: { hawl_start_mode: "manual", hawl_start_on: chosen.iso8601 } }
    end
    assert_redirected_to settings_zakat_path(anchor: "zakat-hawl-start")
    follow_redirect!
    assert_select "#zakat-hawl-start input[value=manual][checked]"
    assert_select "input[type=date][value=?]", chosen.iso8601

    patch settings_zakat_path, params: { zakat_setting: { year_type: "solar" } }
    assert_equal chosen, setting.reload.hawl_start_on
    patch settings_zakat_path, params: { zakat_setting: { hawl_start_mode: "automatic", hawl_start_on: chosen.iso8601 } }
    assert_nil setting.reload.hawl_start_on
  end

  test "invalid manual dates never replace the saved choice or enqueue a calculation" do
    setting = @user.create_zakat_setting!(enabled: true)
    assert_no_enqueued_jobs(only: ZakatEvaluationJob) do
      [ "", "2025-02-30", Date.tomorrow.iso8601 ].each do |date|
        patch settings_zakat_path, params: { zakat_setting: { hawl_start_mode: "manual", hawl_start_on: date } }
        assert_response :unprocessable_entity
        assert_select "#zakat-hawl-start input[value=manual][checked]"
      end
    end
    assert_nil setting.reload.hawl_start_on
  end

  test "refuses an unknown choice" do
    @user.create_zakat_setting!(enabled: true)

    patch settings_zakat_path, params: { zakat_setting: { nisab_metal: "platinum" } }

    assert_response :unprocessable_entity
    assert_equal "gold", @user.zakat_setting.reload.nisab_metal
  end
end
