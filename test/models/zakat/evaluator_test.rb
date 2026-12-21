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
    weekly_closes(through: as_of)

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

  test "a positive dip preserves only a start-end hawl and its estimate agrees with the chart" do
    zakat_account("Cash", owner: @josh, balances: { @start => 1_000, @start + 1 => 800, @start + 2 => 900 })
    assert_nil evaluate(@start + 1).running_hawl

    @josh.zakat_setting.update!(hawl_method: "start_end", hawl_start_on: @start)
    dip = evaluate(@start + 1)
    assert_equal @start, dip.running_hawl.started_on
    assert_equal 0, dip.running_hawl.zakat_amount
    assert_equal 0, dip.months.last.fetch("zakat").to_d
    recovered = evaluate(@start + 2)
    assert_equal @start, recovered.running_hawl.started_on
    assert_equal 22.5, recovered.running_hawl.zakat_amount
    @josh.zakat_setting.update!(hawl_method: "continuous")
    assert_equal @start + 2, evaluate(@start + 2).running_hawl.started_on
  end

  test "below nisab, no hawl runs" do
    weekly_closes(through: @start + 30)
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
    metal_prices("gold", @start + 20 => 10, @start + 27 => 10)
    zakat_account("Checking", owner: @josh, balances: { @start => 2_000 })

    evaluation = evaluate(@start + 30)

    assert_equal @start + 20, evaluation.hawls.sole.started_on
    disclosure = evaluation.disclosures.find { |item| item["kind"] == "missing_metal_price" }
    assert_equal (@start + 20).to_s, disclosure["date"], "names the day prices start"
  end

  test "the silver nisab and a solar year follow the person's settings" do
    @josh.zakat_setting.update!(nisab_metal: "silver", year_type: "solar")
    metal_prices("silver", @start => 1)
    weekly_closes(through: @start + 1.year, metal: "silver", price: 1)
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
    weekly_closes(through: Date.new(2025, 3, 20))
    zakat_account("Checking", owner: @josh, balances: { @start => 1_000, Date.new(2025, 2, 10) => 500, Date.new(2025, 3, 5) => 4_000 })

    months = evaluate(Date.new(2025, 3, 20)).months

    assert_equal [ "2025-01-01", "2025-02-01", "2025-03-01" ], months.map { |month| month["month"] }
    assert_equal [ "25.0", "0.0", "100.0" ], months.map { |month| BigDecimal(month["zakat"]).round(2).to_s }
    assert_equal [ "2025-01-31", "2025-02-28", "2025-03-20" ], months.map { |month| month["date"] }
    assert_equal BigDecimal("4000"), BigDecimal(months.last["wealth"])
  end

  test "no balances stays unknown but one missing account does not hide known wealth" do
    savings = zakat_account("Savings", owner: @josh, balances: { @start => 1_000 })
    savings.balances.delete_all

    assert_equal "missing_data", evaluate(@start).status
    zakat_account("Checking", owner: @josh, balances: { @start => 2_000 })
    result = evaluate(@start)

    assert_equal 2_000, result.wealth
    assert_equal @start, result.running_hawl.started_on
    assert_nil result.lines.find { |line| line["name"] == "Savings" }["amount"]
    assert_equal "Savings", result.disclosures.sole["account_name"]
  end

  test "automatic and manual hawls keep running as later balances and debts become available" do
    zakat_account("Checking", owner: @josh, balances: { @start => 1_000 })
    zakat_account("Savings", owner: @josh, balances: { @start + 3 => 500 })
    zakat_account("Card", owner: @josh, type: CreditCard, balances: { @start + 4 => 200 })

    [ nil, @start + 1 ].each do |chosen|
      @josh.zakat_setting.update!(hawl_start_on: chosen)
      result = evaluate(@start + 5)
      hawl = result.hawls.sole
      assert_equal chosen || @start, hawl.started_on
      assert_equal 1_000, hawl.start_wealth
      assert_equal 1_300, hawl.latest_wealth
      assert_equal 32.5, result.months.last.fetch("zakat").to_d
      assert_nil result.hawl_start_issue
      assert_equal %w[Card Savings], result.disclosures.pluck("account_name").sort
    end
  end

  test "reports both a late metal price and the missing conversion once prices start" do
    @josh.zakat_setting.update!(currency: "EUR")
    zakat_account("Savings", owner: @josh, currency: "EUR", balances: { @start - 1 => 1_000 })

    result = evaluate(@start)

    assert_nil result.nisab
    assert_equal %w[missing_exchange_rate missing_metal_price], result.disclosures.pluck("kind").sort
  end

  test "monthly estimates use the hawl minimum known at that date and reset after a break" do
    weekly_closes(through: @start + 32)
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

  test "expired FX makes both wealth and nisab unknown until a new quote arrives" do
    @josh.zakat_setting.update!(currency: "EUR")
    zakat_account("Savings", owner: @josh, balances: { @start => 2_000 })
    [ @start, @start + 7 ].each do |date|
      ExchangeRate.create!(from_currency: "USD", to_currency: "EUR", date: date, rate: 0.5)
    end

    assert_equal 425, evaluate(@start + 5).nisab
    expired = evaluate(@start + 6)
    assert_nil expired.wealth
    assert_nil expired.nisab
    assert_equal "missing_data", expired.status
    recovered = evaluate(@start + 7)
    assert_equal @start + 7, recovered.running_hawl.started_on
    assert_equal [ "Savings", "gold" ], recovered.disclosures.pluck("account_name").sort
    assert_equal [ (@start + 6).iso8601 ], recovered.disclosures.pluck("date").uniq
  end

  test "a failed import cannot hide a gap between the opening price and yesterday's close" do
    zakat_account("Savings", owner: @josh, balances: { @start => 1_000 })
    original = evaluate(@start)
    metal_prices("gold", @start + 19 => 10)
    provider = Provider::YahooFinance.new
    MetalPrice.stubs(:provider).returns(provider)
    provider.stubs(:fetch_metal_prices)
      .returns(Provider::Response.new(success?: false, data: nil, error: Provider::Error.new("offline")))

    assert_raises(Provider::Error) { Zakat::Evaluator.new(@josh, as_of: @start + 20).evaluate!(import: true) }
    assert_equal @start, original.reload.as_of
    assert_equal @start, original.running_hawl.started_on
  end

  test "a first Saturday import includes the preceding close and never uses a future price" do
    saturday = Date.new(2025, 1, 4)
    @josh.zakat_setting.update!(nisab_metal: "silver", hawl_start_on: saturday)
    zakat_account("Savings", owner: @josh, balances: { @start => 1_000 })
    friday = saturday - 1
    price = Provider::MetalPriceConcept::Price.new(metal: "silver", date: friday, price_per_gram: 1, currency: "USD")
    provider = Provider::YahooFinance.new
    MetalPrice.stubs(:provider).returns(provider)
    provider.expects(:fetch_metal_prices).with(metal: "silver", start_date: saturday - 7, end_date: friday)
      .returns(Provider::Response.new(success?: true, data: [ price ], error: nil))

    result = Zakat::Evaluator.new(@josh, as_of: saturday).evaluate!(import: true)
    assert_equal friday, result.metal_price_on
    assert_equal saturday, result.running_hawl.started_on
    assert_equal 595, result.nisab
  end

  test "an empty response and no price on or before the date leave eligibility unknown" do
    @josh.zakat_setting.update!(nisab_metal: "silver")
    metal_prices("silver", @start + 1 => 1)
    zakat_account("Savings", owner: @josh, balances: { @start => 1_000 })
    provider = Provider::YahooFinance.new
    MetalPrice.stubs(:provider).returns(provider)
    provider.expects(:fetch_metal_prices).returns(Provider::Response.new(success?: true, data: [], error: nil))

    result = Zakat::Evaluator.new(@josh, as_of: @start).evaluate!(import: true)
    assert_equal "missing_data", result.status
    assert_nil result.nisab
    assert_nil result.months.last.fetch("zakat")
    assert_empty result.hawls
    assert_equal "missing_metal_price", result.disclosures.sole["kind"]
  end

  test "a week without a fresh price cannot silently sustain a hawl indefinitely" do
    zakat_account("Savings", owner: @josh, balances: { @start => 1_000 })
    metal_prices("gold", @start + 9 => 10)
    assert_equal 850, evaluate(@start + 7).nisab
    unknown = evaluate(@start + 8)
    assert_nil unknown.nisab
    assert_nil unknown.metal_price_on
    assert_equal "missing_data", unknown.hawls.sole.stop_reason
    resumed = evaluate(@start + 9)
    assert_equal @start + 9, resumed.running_hawl.started_on
    assert_includes resumed.disclosures.pluck("kind"), "metal_price_gap"
  end

  test "changing hawl dates on a weekend reuses Friday's close without calling Yahoo" do
    friday = Date.new(2025, 1, 3)
    metal_prices("gold", friday => 11)
    zakat_account("Savings", owner: @josh, balances: { @start => 1_000 })
    provider = Provider::YahooFinance.new
    MetalPrice.stubs(:provider).returns(provider)
    provider.expects(:fetch_metal_prices).never

    [ friday, friday + 1, nil ].each do |chosen|
      @josh.zakat_setting.update!(hawl_start_on: chosen)
      result = Zakat::Evaluator.new(@josh, as_of: friday + 2).evaluate!(import: true)
      assert_equal chosen || @start, result.running_hawl.started_on
      assert_equal friday, result.reload.metal_price_on
      travel_to(friday + 2) { refute result.outdated? }
      assert_equal 935, result.nisab
      assert_equal 25, result.running_hawl.zakat_amount
    end
  end

  test "a rate limit on the current day uses the previous close and discloses its date" do
    zakat_account("Savings", owner: @josh, balances: { @start => 1_000 })
    @josh.zakat_setting.update!(hawl_start_on: @start + 1)
    provider = Provider::YahooFinance.new
    MetalPrice.stubs(:provider).returns(provider)
    error = Provider::YahooFinance::RateLimitError.new("rate limited")
    provider.expects(:fetch_metal_prices).returns(Provider::Response.new(success?: false, data: nil, error: error))

    result = Zakat::Evaluator.new(@josh, as_of: @start + 1).evaluate!(import: true)
    assert_equal @start + 1, result.running_hawl.started_on
    assert_equal 850, result.nisab
    assert_equal "stale_metal_price", result.disclosures.sole["kind"]
    assert_equal @start.iso8601, result.disclosures.sole["date"]
  end

  test "a failed metal request with a missing prior close keeps the previous calculation" do
    zakat_account("Savings", owner: @josh, balances: { @start => 1_000 })
    original = evaluate(@start)
    provider = Provider::YahooFinance.new
    MetalPrice.stubs(:provider).returns(provider)
    provider.expects(:fetch_metal_prices).returns(Provider::Response.new(success?: false, data: nil, error: Provider::Error.new("offline")))

    assert_raises(Provider::Error) { Zakat::Evaluator.new(@josh, as_of: @start + 2).evaluate!(import: true) }
    assert_equal @start, original.reload.as_of
  end

  test "old fixed lunar dates are marked outdated until recalculation" do
    zakat_account("Savings", owner: @josh, balances: { @start => 1_000 })
    travel_to(@start.noon) do
      result = evaluate(@start)
      refute result.outdated?
      result.update!(settings: result.settings.except("lunar_calendar"))
      assert result.outdated?
    end
  end

  test "a chosen start carries balances forward and excludes earlier hawls and lows until reset" do
    @josh.zakat_setting.update!(zakat_base: "minimum")
    zakat_account("Savings", owner: @josh, balances: { @start => 1_000, @start + 365 => 2_000 })
    chosen = @start + 375
    weekly_closes(through: chosen + 1)
    original = evaluate(chosen + 1)
    assert_equal 1, original.completed_hawls.size

    @josh.zakat_setting.update!(hawl_start_on: chosen)
    assert original.outdated?
    result = evaluate(chosen + 1)
    assert_equal chosen.iso8601, result.setting(:hawl_start_on)
    assert_equal chosen, result.hawls.sole.started_on
    assert_equal 50, result.running_hawl.zakat_amount
    assert_equal 50, result.months.sole.fetch("zakat").to_d

    @josh.zakat_setting.update!(hawl_start_on: nil)
    restored = evaluate(chosen + 1)
    assert_equal @start, restored.completed_hawls.sole.started_on
    assert_nil restored.setting(:hawl_start_on)
  end

  test "a chosen date cannot force a start below nisab or override continuity" do
    @josh.zakat_setting.update!(hawl_start_on: @start + 1)
    zakat_account("Checking", owner: @josh, balances: { @start => 1_000, @start + 1 => 500, @start + 2 => 850, @start + 3 => 800 })

    result = evaluate(@start + 3)
    assert_equal @start + 2, result.hawls.sole.started_on
    assert_equal "below_nisab", result.hawls.sole.stop_reason
    assert_equal :below_nisab, result.hawl_start_issue
  end

  test "a chosen date before the first balance is disclosed and never invents a year of wealth" do
    @josh.zakat_setting.update!(hawl_start_on: @start - 400)
    zakat_account("Checking", owner: @josh, balances: { @start => 1_000 })

    result = evaluate(@start + 1)
    assert_equal @start, result.hawls.sole.started_on
    assert_equal :missing_data, result.hawl_start_issue
    assert_equal "missing_start_history", result.disclosures.sole["kind"]
  end

  test "an expired quote keeps a start and end hawl open with no current estimate until prices recover" do
    @josh.zakat_setting.update!(hawl_method: "start_end")
    zakat_account("Checking", owner: @josh, balances: { @start => 1_000 })

    gap = evaluate(@start + 8)
    assert_equal "missing_data", gap.status
    assert_equal @start, gap.running_hawl&.started_on
    assert_nil gap.current_estimate_money
    assert_nil gap.months.last.fetch("zakat")
    assert_equal "metal_price_gap", gap.disclosures.sole["kind"]

    metal_prices("gold", @start + 9 => 10)
    restored = evaluate(@start + 9)
    assert_equal @start, restored.running_hawl.started_on
    assert_equal 25, restored.running_hawl.zakat_amount
  end

  private
    def weekly_closes(through:, metal: "gold", price: 10)
      metal_prices(metal, ((@start + 7)..through).step(7).index_with(price))
    end

    def evaluate(as_of)
      Zakat::Evaluator.new(@josh, as_of: as_of).evaluate!
    end
end
