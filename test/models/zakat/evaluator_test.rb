require "test_helper"

class Zakat::EvaluatorTest < ActiveSupport::TestCase
  include ZakatTestHelper

  setup do
    @josh = users(:josh)
    @start = Date.new(2025, 1, 1)
    enable_zakat(@josh)
    # 85 g of gold at $10 a gram: a nisab of $850.
    metal_prices("gold", @start => 10)
  end

  test "stores every hawl with its dates, thresholds and Zakat, traceable to the history" do
    zakat_account("Checking", owner: @josh, balances: { @start => 1_000, @start + 100 => 800, @start + 101 => 2_000 })
    as_of = @start + 101 + 354 + 10

    evaluation = evaluate(as_of)

    assert_equal "hawl_running", evaluation.status
    assert_equal %w[broken completed running], evaluation.hawls.map(&:status)

    broken, completed, running = evaluation.hawls
    assert_equal @start, broken.started_on
    assert_equal @start + 100, broken.stopped_on
    assert_equal "below_nisab", broken.stop_reason
    assert_equal BigDecimal("850"), broken.stop_nisab

    assert_equal @start + 101, completed.started_on
    assert_equal @start + 101 + 354, completed.ends_on
    assert_equal Money.new(50, "USD"), completed.zakat_amount_money

    assert_equal completed.ends_on, running.started_on
    assert_equal Money.new(2_000, "USD"), evaluation.wealth_money
    assert_equal Money.new(850, "USD"), evaluation.nisab_money
    assert_equal "gold", evaluation.setting(:nisab_metal)
  end

  test "below nisab, no hawl runs" do
    zakat_account("Checking", owner: @josh, balances: { @start => 100 })

    assert_equal "below_nisab", evaluate(@start + 30).status
  end

  test "with no counted account there is nothing to evaluate" do
    zakat_account("Car", owner: @josh, balances: { @start => 50_000 }, type: Vehicle)

    evaluation = evaluate(@start + 30)

    assert_equal "no_accounts", evaluation.status
    assert_empty evaluation.hawls
  end

  test "a missing metal price is disclosed and stops the hawl from starting before it" do
    MetalPrice.delete_all
    metal_prices("gold", @start + 20 => 10)
    zakat_account("Checking", owner: @josh, balances: { @start => 2_000 })

    evaluation = evaluate(@start + 30)

    assert_equal @start + 20, evaluation.hawls.sole.started_on
    disclosure = evaluation.disclosures.find { |item| item["kind"] == "missing_metal_price" }
    assert_equal (@start + 20).to_s, disclosure["date"], "names the day prices start"
  end

  test "the silver nisab and a solar year follow the person's settings" do
    @josh.zakat_setting.update!(nisab_metal: "silver", year_type: "solar")
    metal_prices("silver", @start => 1)
    zakat_account("Checking", owner: @josh, balances: { @start => 1_000 })

    evaluation = evaluate(@start + 1.year)

    assert_equal BigDecimal("595"), evaluation.nisab
    completed = evaluation.hawls.first
    assert_equal "completed", completed.status
    assert_equal BigDecimal("25.77"), completed.zakat_amount
  end

  test "amounts are worked out in the person's chosen currency" do
    @josh.zakat_setting.update!(currency: "EUR")
    ExchangeRate.create!(from_currency: "USD", to_currency: "EUR", date: @start, rate: 0.5)
    zakat_account("Checking", owner: @josh, balances: { @start => 2_000 })

    evaluation = evaluate(@start + 5)

    assert_equal "EUR", evaluation.currency
    assert_equal Money.new(1_000, "EUR"), evaluation.wealth_money
    assert_equal Money.new(425, "EUR"), evaluation.nisab_money
  end

  test "evaluating again replaces the stored result" do
    zakat_account("Checking", owner: @josh, balances: { @start => 2_000 })

    evaluate(@start + 5)
    evaluate(@start + 6)

    assert_equal 1, ZakatEvaluation.where(user: @josh).count
    assert_equal 1, @josh.reload.zakat_evaluation.hawls.count
  end

  test "importing first asks the provider for the metal prices and rates the history needs" do
    zakat_account("Checking", owner: @josh, balances: { @start => 2_000 })
    MetalPrice.expects(:import_range).with(metal: "gold", start_date: @start, end_date: @start + 5)
    ExchangeRate.expects(:import_provider_rates).never

    Zakat::Evaluator.new(@josh, as_of: @start + 5).evaluate!(import: true)
  end

  test "estimates the Zakat for each of the last 12 months, as if a hawl completed at its end" do
    zakat_account("Checking", owner: @josh, balances: { @start => 1_000, Date.new(2025, 2, 10) => 500, Date.new(2025, 3, 5) => 4_000 })

    months = evaluate(Date.new(2025, 3, 20)).months

    assert_equal [ "2025-01-01", "2025-02-01", "2025-03-01" ], months.map { |month| month["month"] }
    assert_equal [ "25.0", "0.0", "100.0" ], months.map { |month| BigDecimal(month["zakat"]).round(2).to_s }
    assert_equal [ "2025-01-31", "2025-02-28", "2025-03-20" ], months.map { |month| month["date"] }
    assert_equal BigDecimal("4000"), BigDecimal(months.last["wealth"])
  end

  test "a counted account with no history is missing data, even beside a funded account" do
    savings = zakat_account("Savings", owner: @josh, balances: { @start => 1_000 })
    savings.balances.delete_all

    assert_equal "missing_data", evaluate(@start).status
    zakat_account("Checking", owner: @josh, balances: { @start => 2_000 })
    result = evaluate(@start)

    assert_nil result.wealth
    assert_empty result.hawls
    assert_equal "Savings", result.disclosures.sole["account_name"]
  end

  test "reports both a late metal price and the missing conversion once prices start" do
    @josh.zakat_setting.update!(currency: "EUR")
    zakat_account("Savings", owner: @josh, currency: "EUR", balances: { @start - 1 => 1_000 })

    result = evaluate(@start)

    assert_nil result.nisab
    assert_equal %w[missing_exchange_rate missing_metal_price], result.disclosures.pluck("kind").sort
  end

  test "monthly estimates use the hawl minimum known at that date and reset after a break" do
    @josh.zakat_setting.update!(zakat_base: "minimum")
    zakat_account("Checking", owner: @josh, balances: { @start => 1_000, @start + 1 => 2_000, @start + 31 => 500, @start + 32 => 3_000 })

    assert_equal [ 25, 75 ], evaluate(@start + 32).months.map { |month| month["zakat"].to_d }
  end

  test "an earlier evaluation cannot replace a newer result and its hawls" do
    zakat_account("Checking", owner: @josh, balances: { @start => 1_000, @start + 1 => 500 })
    latest = evaluate(@start + 1)
    evaluate(@start)

    assert_equal @start + 1, latest.reload.as_of
    assert_equal "broken", latest.hawls.sole.status
  end

  test "a failed hawl write rolls back the whole replacement" do
    zakat_account("Checking", owner: @josh, balances: { @start => 1_000, @start + 1 => 500 })
    previous = evaluate(@start)
    ZakatHawl.expects(:insert_all!).raises(ActiveRecord::StatementInvalid)

    assert_raises(ActiveRecord::StatementInvalid) { evaluate(@start + 1) }
    assert_equal @start, previous.reload.as_of
    assert_equal "running", previous.hawls.sole.status
  end

  test "a same-day job that finishes late cannot publish its old settings" do
    zakat_account("Savings", owner: @josh, balances: { @start => 1_000 })
    importer = Object.new
    newer_job = lambda do
      ZakatSetting.find_by!(user: @josh).update!(year_type: "solar")
      Zakat::Evaluator.new(User.find(@josh.id), as_of: @start).evaluate!
    end
    importer.define_singleton_method(:import!) { newer_job.call }
    Zakat::MarketData.expects(:new).returns(importer)

    Zakat::Evaluator.new(@josh, as_of: @start).evaluate!(import: true)

    result = @josh.reload.zakat_evaluation
    assert_equal "solar", result.setting(:year_type)
    assert_equal @start + 1.year, result.hawls.sole.ends_on
  end

  test "a fractional choice applies only to the member's share and disappears with the account" do
    joint = zakat_account("Joint", owner: @josh, balances: { @start => 20_000 })
    joint.share_with!(users(:ann), permission: "full_control", include_in_finances: true)
    @josh.zakat_account_choices.create!(account: joint, counted: true, percent: "12.55")

    assert_equal 1_255, evaluate(@start).wealth
    joint.destroy!
    result = evaluate(@start)

    assert_equal "no_accounts", result.status
    assert_empty result.lines
    assert_empty result.hawls
  end

  test "an exchange rate import failure leaves a visible gap and a support log" do
    zakat_account("Savings", owner: @josh, currency: "EUR", balances: { @start => 1_000 })
    MetalPrice.stubs(:import_range)
    ExchangeRate.expects(:import_provider_rates).raises(Timeout::Error)

    result = Zakat::Evaluator.new(@josh, as_of: @start).evaluate!(import: true)

    assert_equal "missing_data", result.status
    assert_equal "missing_exchange_rate", result.disclosures.sole["kind"]
    assert DebugLogEntry.exists?(source: "Zakat::MarketData", family: zakat_family, level: "warn")
  end

  private
    def evaluate(as_of)
      Zakat::Evaluator.new(@josh, as_of: as_of).evaluate!
    end
end
