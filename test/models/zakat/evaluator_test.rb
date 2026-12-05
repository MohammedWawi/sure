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

  private
    def evaluate(as_of)
      Zakat::Evaluator.new(@josh, as_of: as_of).evaluate!
    end
end
