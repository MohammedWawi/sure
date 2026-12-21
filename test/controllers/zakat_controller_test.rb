require "test_helper"

class ZakatControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    sign_in @user = users(:family_admin)
  end

  test "sends someone without Zakat to its settings" do
    get zakat_path

    assert_redirected_to settings_zakat_path
  end

  test "revoking a share hides the previous Zakat result on both pages even when refresh fails" do
    Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new)
    member = users(:family_member)
    sign_in member
    member.create_zakat_setting!(enabled: true)
    zakat_evaluation_for(member)
    get zakat_path
    assert_select "#zakat-accounts-title"
    get reports_path
    assert_select "[data-section-key=zakat] #zakat-summary-title"

    account_shares(:depository_shared_with_member).destroy!
    [ :pending, :failed ].each do |state|
      if state == :failed
        Zakat::Evaluator.any_instance.stubs(:evaluate!).raises(Timeout::Error)
        assert_raises(Timeout::Error) { ZakatEvaluationJob.perform_now(member) }
      end
      get zakat_path
      assert_select "#zakat-accounts-title, #zakat-summary-title, #zakat-hawls-title", count: 0
      assert_no_match(/Checking Account|5,000\.00/, response.body)
      get reports_path
      assert_select "[data-section-key=zakat] #zakat-summary-title", count: 0
      assert_select "[data-section-key=zakat] p", text: /calculation failed/i if state == :failed
    end
  end

  test "the first result runs in the background without a second job on page load" do
    assert_enqueued_with(job: ZakatEvaluationJob, args: [ @user ]) { @user.create_zakat_setting!(enabled: true) }
    assert_no_enqueued_jobs(only: ZakatEvaluationJob) { get zakat_path }

    assert_response :success
    assert_select "turbo-frame[data-polling-url-value]"
  end

  test "shows the stored result: the due Zakat, every hawl, the accounts, missing data and the settings used" do
    @user.create_zakat_setting!(enabled: true)
    evaluation = zakat_evaluation_for(@user)

    get zakat_path

    assert_response :success
    assert_select "#zakat-summary-title", text: I18n.t("zakat.summary.status.hawl_running.title")
    assert_select "dd", text: /1 Sha.ban 1447 AH/
    assert_select "dd", text: /30 Rajab 1448 AH/
    assert_select "#zakat-completed-title"
    assert_select "a[href=?]", settings_zakat_path(anchor: "zakat-hawl-start")
    assert_select "p", text: /already paid/
    assert_select "#zakat-hawls-title"
    assert_select "td", text: /#{I18n.t("zakat.hawls.reasons.below_nisab")}/
    assert_select "td", text: "Checking Account"
    assert_match "Checking Account: no exchange rate from", response.body
    assert_select "details summary", text: /1 gap in your data/
    assert_select "#zakat-months-title"
    assert_select "#zakat-basis-title"
    assert_equal 3, evaluation.hawls.count
    assert_select "#zakat-quote time", count: 0
  end

  test "a previous fixed-day calculation keeps its original label until replaced" do
    @user.create_zakat_setting!(enabled: true)
    evaluation = zakat_evaluation_for(@user)
    evaluation.update!(settings: evaluation.settings.except("lunar_calendar"))
    get zakat_path
    assert_select "section[aria-labelledby=zakat-basis-title]", text: /354 days/
    assert_select "section[aria-labelledby=zakat-basis-title]", text: /tabular Hijri/, count: 0
  end

  test "separates the chosen date, first eligible day, current hawl and saved quote" do
    chosen = Date.new(2024, 12, 20)
    @user.create_zakat_setting!(enabled: true, hawl_start_on: chosen)
    evaluation = zakat_evaluation_for(@user)
    quote = evaluation.as_of - 1
    evaluation.update!(settings: evaluation.settings.merge("metal_price_on" => quote.iso8601))

    get zakat_path

    assert_select "section[aria-labelledby=zakat-summary-title]" do
      [ chosen, evaluation.hawls.first.started_on, evaluation.running_hawl.started_on, evaluation.running_hawl.ends_on ].each do |day|
        assert_select "time[datetime=?]", day.iso8601
      end
      assert_select "#zakat-quote time[datetime=?]", quote.iso8601
      assert_select "#zakat-quote", text: /Gold.*85 g.*\$850.00.*\$10.00/m
    end
  end

  test "explains the saved method and percentage while newer settings are pending" do
    setting = @user.create_zakat_setting!(enabled: true, hawl_method: "start_end")
    evaluation = zakat_evaluation_for(@user)
    evaluation.update!(lines: [ evaluation.lines.first.merge("percent" => "12.55") ], as_of: Date.current,
                       disclosures: [ { kind: "history_starts_later", account_id: accounts(:depository).id, account_name: "Savings", date: nil } ])
    setting.update!(hawl_method: "continuous")

    get zakat_path

    assert_select "td", text: "Counted at 12.55%"
    assert_select "p", text: /stays positive.*at or above nisab on the last day/
    assert_select "p", text: /previous calculation/
    assert_select "section[aria-labelledby=zakat-completed-title] p", text: /incomplete account history/i
    assert_select "section[aria-labelledby=zakat-summary-title]" do
      assert_select "details li", text: "Savings has no balance history."
      assert_select "p", text: /Estimates use available balances/
    end
  end

  test "a running hawl below nisab shows zero and explains why the start date is kept" do
    @user.create_zakat_setting!(enabled: true, hawl_method: "start_end")
    evaluation = zakat_evaluation_for(@user)
    evaluation.update!(wealth: 800)
    evaluation.running_hawl.update!(latest_wealth: 800, base: 800, zakat_amount: 20)

    get zakat_path
    assert_select "section[aria-labelledby=zakat-summary-title]" do
      assert_select "p", text: "$0.00"
      assert_select "p", text: /tracking continues/i
      assert_select "p", text: /2.5% of/, count: 0
      assert_select "#zakat-quote dd", text: /at this nisab/, count: 0
    end
  end

  test "the monthly chart distinguishes missing estimates without exposing amounts in tooltips" do
    @user.create_zakat_setting!(enabled: true)
    result = zakat_evaluation_for(@user)
    result.update!(months: result.months + [ result.months.last.merge("month" => "2026-07-01", "zakat" => nil) ])
    get zakat_path

    assert_select "section[aria-labelledby=zakat-months-title]" do
      assert_select "[title*='$']", count: 0
      assert_select "[title=?]", I18n.t("zakat.summary.unknown"), count: 1
      assert_select "td", text: "$0.00"
    end
  end

  test "the accounts table explains an in-transit adjustment without treating it as an account" do
    @user.create_zakat_setting!(enabled: true)
    evaluation = zakat_evaluation_for(@user)
    evaluation.update!(wealth: 4_900, settings: evaluation.settings.merge("transfer_adjustment" => "-100"))
    get zakat_path

    assert_select "section[aria-labelledby=zakat-accounts-title]" do
      assert_select ".privacy-sensitive", text: /transfers in transit.*-\$100\.00/i
      assert_select "tfoot th", text: /1 account/
      assert_select "tfoot td:last-child", text: "$4,900.00"
    end
  end

  test "the accounts footer separates full balances less debt from the member's net zakatable wealth" do
    @user.create_zakat_setting!(enabled: true)
    evaluation = zakat_evaluation_for(@user)
    cash = evaluation.lines.first.merge("owners" => 2, "amount" => "2500")
    debt = cash.merge("name" => "Card", "owners" => 1, "liability" => true, "balance" => "100", "amount" => "-100")
    car = cash.merge("name" => "Car", "counted" => false, "balance" => "500", "amount" => nil)
    evaluation.update!(lines: [ cash, debt, car ], wealth: 2_400)

    get zakat_path

    assert_select "section[aria-labelledby=zakat-accounts-title] tfoot tr" do
      assert_select "th[scope=row]", text: /3 accounts/
      assert_select "td.privacy-sensitive", text: "$5,400.00"
      assert_select "td:last-child.privacy-sensitive", text: "$2,400.00"
    end
  end

  test "the accounts footer separates currencies and preserves unknown totals" do
    @user.create_zakat_setting!(enabled: true)
    evaluation = zakat_evaluation_for(@user)
    cash = evaluation.lines.first
    euros = cash.merge("name" => "Travel", "balance" => "100", "currency" => "EUR", "amount" => nil)
    missing = cash.merge("name" => "Savings", "balance" => nil, "amount" => nil)
    evaluation.update!(lines: [ cash, euros, missing ], status: "missing_data", wealth: nil)

    get zakat_path

    assert_select "section[aria-labelledby=zakat-accounts-title] tfoot" do
      assert_select "th", text: /Known/
      assert_select "td:nth-child(2)", text: /5,000\.00.*USD.*100\.00.*EUR/m
      assert_select "td:last-child", text: "Unknown"
    end
  end

  test "flags account edits until the result has been refreshed" do
    @user.create_zakat_setting!(enabled: true)
    evaluation = zakat_evaluation_for(@user)
    evaluation.update!(as_of: Date.current, evaluated_at: 1.minute.ago)
    @user.zakat_account_choices.create!(account: accounts(:depository), counted: false)

    get zakat_path
    assert_select "p", text: /previous calculation/

    evaluation.update!(evaluated_at: Time.current)
    get zakat_path
    assert_select "p", text: /previous calculation/, count: 0
  end

  test "recalculates on request" do
    @user.create_zakat_setting!(enabled: true)

    assert_enqueued_with(job: ZakatEvaluationJob, args: [ @user ]) { post zakat_evaluation_path }

    assert_redirected_to zakat_path
  end

  test "a failed first calculation stops refreshing and retrying is explicit" do
    @user.create_zakat_setting!(enabled: true)
    Zakat::Evaluator.any_instance.stubs(:evaluate!).raises(Timeout::Error, "private details")
    assert_raises(Timeout::Error) { ZakatEvaluationJob.perform_now(@user) }

    assert_no_enqueued_jobs(only: ZakatEvaluationJob) { get zakat_path }
    assert_select "p", text: /calculation failed/i
    assert_select "[data-polling-url-value]", count: 0
    assert_no_match(/private details|Working out your Zakat/, response.body)

    post zakat_evaluation_path
    follow_redirect!
    assert_select "turbo-frame[data-polling-url-value]"
    assert_no_enqueued_jobs(only: ZakatEvaluationJob) { get zakat_path, headers: { "Turbo-Frame" => "zakat-result" } }
    travel 3.minutes do
      get zakat_path
      assert_select "turbo-frame[data-polling-url-value]", count: 0
      assert_select "p", text: /Recalculate/
    end
  end

  test "a failed refresh keeps the last estimate and the warning clears on success" do
    @user.create_zakat_setting!(enabled: true)
    result = zakat_evaluation_for(@user)
    result.update!(as_of: Date.yesterday)
    Zakat::MarketData.any_instance.stubs(:import!).raises(Timeout::Error, "private details").then.returns(false)
    assert_raises(Timeout::Error) { ZakatEvaluationJob.perform_now(@user) }
    get zakat_path
    assert_select "p", text: /calculation failed.*previous calculation/i
    assert_select "#zakat-summary-title"
    assert_no_match(/private details|Refresh shortly/, response.body)
    perform_enqueued_jobs(only: ZakatEvaluationJob) { post zakat_evaluation_path }
    follow_redirect!
    assert_response :success
    assert_equal Date.current, result.reload.as_of
    assert_select "p", text: /calculation failed/i, count: 0
    assert_select "p", text: /previous calculation/, count: 0
    assert_select "turbo-frame[data-polling-url-value]", count: 0
  end

  test "Zakat and Reports keep the dates but hide the projection when today's nisab is unknown" do
    @user.create_zakat_setting!(enabled: true, hawl_method: "start_end")
    evaluation = zakat_evaluation_for(@user)
    evaluation.update!(status: "missing_data", nisab: nil, settings: @user.zakat_setting.snapshot)

    [ zakat_path, reports_path ].each do |path|
      get path
      assert_response :success
      assert_select "p", text: /tracking continues/i
      assert_select ".privacy-sensitive p", text: "$125.00", count: 0
      assert_select "#zakat-summary-title", text: I18n.t("zakat.summary.status.missing_data.title")
    end
  end

  test "the main navigation always links to Zakat, without loading the member's setting" do
    get root_path

    assert_select "a[href=?]", zakat_path
  end

  private
    def zakat_evaluation_for(user)
      start = Date.new(2025, 1, 1)
      evaluation = user.create_zakat_evaluation!(
        status: "hawl_running", as_of: start + 500, currency: "USD", wealth: 5_000, nisab: 850, price_per_gram: 10,
        settings: user.zakat_setting.snapshot.stringify_keys, evaluated_at: Time.current,
        lines: [ { "account_id" => accounts(:depository).id, "name" => "Checking Account", "liability" => false, "balance" => "5000",
                   "currency" => "USD", "owners" => 1, "percent" => "100", "counted" => true, "amount" => "5000" } ],
        months: [ { "month" => "2026-05-01", "date" => "2026-05-31", "wealth" => "4000", "nisab" => "850", "zakat" => "100" },
                  { "month" => "2026-06-01", "date" => "2026-06-15", "wealth" => "500", "nisab" => "850", "zakat" => "0" } ],
        disclosures: [ { "kind" => "missing_exchange_rate", "account_id" => accounts(:depository).id, "account_name" => "Checking Account", "date" => start.to_s } ]
      )
      hawl = { start_wealth: 1_000, start_nisab: 850, minimum_wealth: 900, minimum_on: start + 10, latest_wealth: 1_000, rate: 0.025, base: 1_000, zakat_amount: 25 }
      evaluation.hawls.create!(hawl.merge(position: 0, status: "broken", started_on: start, ends_on: start + 354, stopped_on: start + 20,
                                          stop_reason: "below_nisab", stop_wealth: 500, stop_nisab: 850))
      evaluation.hawls.create!(hawl.merge(position: 1, status: "completed", started_on: start + 30, ends_on: start + 384, base: 2_000, zakat_amount: 50))
      evaluation.hawls.create!(hawl.merge(position: 2, status: "running", started_on: start + 384, ends_on: start + 738, zakat_amount: 125))
      evaluation
    end
end
