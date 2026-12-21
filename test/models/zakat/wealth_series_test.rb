require "test_helper"

class Zakat::WealthSeriesTest < ActiveSupport::TestCase
  include ZakatTestHelper
  include ActiveJob::TestHelper

  setup do
    @josh = users(:josh)
    @day = Date.new(2026, 1, 1)
  end

  test "adds up counted accounts and takes away deducted debts, carrying balances forward" do
    zakat_account("Checking", owner: @josh, balances: { @day => 1_000, @day + 5 => 1_500 })
    zakat_account("Card", owner: @josh, balances: { @day => 200 }, type: CreditCard)

    net = series(to: @day + 6).net

    assert_equal BigDecimal("800"), net[@day]
    assert_equal BigDecimal("800"), net[@day + 4]
    assert_equal BigDecimal("1300"), net[@day + 6]
  end

  test "converts each day at that day's rate into the person's currency" do
    zakat_account("Euro savings", owner: @josh, balances: { @day => 100 }, currency: "EUR")
    ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: @day, rate: 1.1)
    ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: @day + 2, rate: 1.2)

    net = series(to: @day + 3).net

    assert_equal BigDecimal("110"), net[@day + 1]
    assert_equal BigDecimal("120"), net[@day + 3]
  end

  test "a day without a rate is unknown and disclosed, never counted as zero" do
    zakat_account("Euro savings", owner: @josh, balances: { @day => 100 }, currency: "EUR")
    ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: @day + 2, rate: 1.2)

    wealth = series(to: @day + 3)

    assert_nil wealth.net[@day]
    assert_equal BigDecimal("120"), wealth.net[@day + 2]
    disclosure = wealth.disclosures.sole
    assert_equal :missing_exchange_rate, disclosure.kind
    assert_equal @day, disclosure.date
  end

  test "money already in an account when its history begins is disclosed, as its past is unknown" do
    zakat_account("Checking", owner: @josh, balances: { @day => 1_000 })
    zakat_account("Gold coins", owner: @josh, balances: { @day + 5 => 3_000 })

    wealth = series(to: @day + 6)

    assert_equal BigDecimal("1000"), wealth.net[@day + 4]
    disclosure = wealth.disclosures.sole
    assert_equal [ :history_starts_later, "Gold coins", @day + 5 ], [ disclosure.kind, disclosure.account_name, disclosure.date ]
  end

  test "an account opened empty later on is not missing history" do
    zakat_account("Checking", owner: @josh, balances: { @day => 1_000 })
    zakat_account("New savings", owner: @josh, balances: { @day + 5 => 0, @day + 6 => 400 })

    wealth = series(to: @day + 6)

    assert_empty wealth.disclosures
    assert_equal BigDecimal("1400"), wealth.net[@day + 6]
  end

  test "a transfer between the person's own accounts never changes their wealth while it is on its way" do
    checking = zakat_account("Checking", owner: @josh, balances: { @day => 2_000, @day + 10 => 1_500 })
    savings = zakat_account("Savings", owner: @josh, balances: { @day => 0, @day + 12 => 500 })
    transfer_between(checking, savings, 500, sent_on: @day + 10, arrived_on: @day + 12)

    net = series(to: @day + 13).net

    assert_equal [ BigDecimal("2000") ], (@day..(@day + 13)).map { |date| net[date] }.uniq
  end

  test "lists every account with its part on the last day, counted or not" do
    zakat_account("Checking", owner: @josh, balances: { @day => 1_000 })
    zakat_account("Car", owner: @josh, balances: { @day => 9_000 }, type: Vehicle)

    lines = series(to: @day).lines.index_by(&:name)

    assert_equal BigDecimal("1000"), lines["Checking"].amount
    assert_not lines["Car"].counted
    assert_nil lines["Car"].amount
    assert_equal BigDecimal("9000"), lines["Car"].balance
  end

  test "a transfer needs its own daily rate only while in transit" do
    from = zakat_account("Checking", owner: @josh, balances: { @day => 900 })
    to = zakat_account("Savings", owner: @josh, balances: { @day => 0, @day + 3 => 120 })
    transfer = transfer_between(from, to, 100, sent_on: @day, arrived_on: @day + 3)
    transfer.outflow_transaction.entry.update!(currency: "EUR")
    ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: @day + 1, rate: 1.1)
    ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: @day + 2, rate: 1.2)

    wealth = series(to: @day + 3)

    assert_equal [ nil, 1_010, 1_020, 1_020 ], wealth.net.values
    assert_equal :missing_exchange_rate, wealth.disclosures.sole.kind
    assert_equal @day, wealth.disclosures.sole.date

    MetalPrice.stubs(:import_range)
    ExchangeRate.expects(:import_provider_rates).with(from: "EUR", to: "USD", start_date: @day, end_date: @day + 3)
    Zakat::Evaluator.new(@josh, as_of: @day + 3).evaluate!(import: true)
  end

  test "a card payment credited before the bank debit does not create a day above nisab" do
    bank = zakat_account("Bank", owner: @josh, balances: { @day => 1_000, @day + 2 => 900 })
    card = zakat_account("Card", owner: @josh, type: CreditCard, balances: { @day => 200, @day + 1 => 100 })
    transfer_between(bank, card, 100, sent_on: @day + 2, arrived_on: @day + 1)

    assert_equal [ 800, 800, 800 ], series(to: @day + 2).net.values
    metal_prices("gold", @day => 10)
    evaluation = Zakat::Evaluator.new(@josh, as_of: @day + 1).evaluate!
    assert_equal(-100, evaluation.setting(:transfer_adjustment).to_d)
    settled = Zakat::Evaluator.new(@josh, as_of: @day + 2).evaluate!
    assert_nil settled.setting(:transfer_adjustment)
  end

  test "a card credit on the completion day cannot inflate the completed estimate" do
    due = Zakat.hawl_end(@day, :lunar)
    bank = zakat_account("Bank", owner: @josh, balances: { @day => 1_200, due + 1 => 1_100 })
    card = zakat_account("Card", owner: @josh, type: CreditCard, balances: { @day => 200, due => 100 })
    transfer_between(bank, card, 100, sent_on: due + 1, arrived_on: due)
    wealth = series(to: due + 1)

    Zakat::HawlTracker::METHODS.each do |method|
      tracker = Zakat::HawlTracker.new(dates: wealth.dates, wealth: wealth.net, nisab: wealth.dates.index_with(850), hawl_method: method)
      completed, running = tracker.hawls
      assert_equal 25, completed.zakat_amount
      assert_equal due, running.started_on
    end
  end

  test "confirming and unlinking a cross-date transfer refreshes the saved history" do
    enable_zakat(@josh)
    from = zakat_account("Bank", owner: @josh, balances: { @day => 900 })
    to = zakat_account("Savings", owner: @josh, balances: { @day => 0 })
    transfer = transfer_between(from, to, 100, sent_on: @day, arrived_on: @day + 1)
    transfer.update!(status: "pending")
    clear_enqueued_jobs

    assert_enqueued_with(job: ZakatEvaluationJob, args: [ @josh ]) do
      transfer.with_edit_lock do
        transfer.confirm!
        transfer.update!(notes: "Settled")
      end
    end
    assert_equal 1_000, series(to: @day).net[@day]
    assert_enqueued_with(job: ZakatEvaluationJob, args: [ @josh ]) { transfer.destroy! }
    assert_equal 900, series(to: @day).net[@day]
  end

  test "disabled savings count before the cutoff without carrying the old balance into the new account" do
    old = zakat_account("Old bank", owner: @josh, balances: { @day => 1_000 })
    old.update!(status: "disabled", disabled_at: (@day + 2).noon)
    zakat_account("New bank", owner: @josh, balances: { @day + 2 => 1_000 })

    wealth = series(to: @day + 3)
    assert_equal [ 1_000, 1_000, 1_000, 1_000 ], wealth.net.values
    assert_equal [ "New bank" ], wealth.lines.map(&:name)
  end

  test "a manual start keeps funds on the way from a bank disabled after the debit" do
    bank = zakat_account("Bank", owner: @josh, balances: { @day => 1_000, @day + 1 => 0 })
    savings = zakat_account("New bank", owner: @josh, balances: { @day => 0, @day + 3 => 1_000 })
    transfer_between(bank, savings, 1_000, sent_on: @day + 1, arrived_on: @day + 3)
    bank.update!(status: "disabled", disabled_at: (@day + 2).noon)

    wealth = series(from: @day + 2, to: @day + 3)
    assert_equal [ 1_000, 1_000 ], wealth.net.values
    assert_includes wealth.historical_account_ids, bank.id
  end

  test "a confirmed transfer alone cannot establish wealth without a recorded balance on an active account" do
    bank = zakat_account("Bank", owner: @josh, balances: { @day => 1_000, @day + 1 => 0 })
    savings = zakat_account("New bank", owner: @josh, balances: { @day + 3 => 1_000 })
    transfer_between(bank, savings, 1_000, sent_on: @day + 1, arrived_on: @day + 3)
    bank.update!(status: "disabled", disabled_at: (@day + 2).noon)

    assert_equal [ 1_000, 1_000, nil, 1_000 ], series(to: @day + 3).net.values

    manual = series(from: @day + 2, to: @day + 3).net
    assert_nil manual[@day + 2]
    assert_equal 1_000, manual.fetch(@day + 3)
  end

  test "a pending transfer suggestion cannot change wealth" do
    from = zakat_account("Checking", owner: @josh, balances: { @day => 900 })
    to = zakat_account("Savings", owner: @josh, balances: { @day => 0 })
    transfer_between(from, to, 100, sent_on: @day, arrived_on: @day + 1).update!(status: "pending")

    assert_equal 900, series(to: @day).net[@day]
  end

  test "a zero percent account needs neither history nor exchange rates" do
    zakat_account("Checking", owner: @josh, balances: { @day => 1_000 })
    ignored = zakat_account("Savings", owner: @josh, currency: "EUR", balances: { @day + 1 => 100 })
    @josh.zakat_account_choices.create!(account: ignored, counted: true, percent: 0)

    wealth = series(to: @day + 1)
    assert_equal [ 1_000, 1_000 ], wealth.net.values
    assert_empty wealth.disclosures
    assert_equal 0, wealth.lines.find { |line| line.account_id == ignored.id }.amount
  end

  test "a recorded zero needs no exchange rate but a nonzero balance does" do
    zakat_account("Savings", owner: @josh, balances: { @day => 20_000 })
    euros = zakat_account("Euros", owner: @josh, currency: "EUR", balances: { @day => 0, @day + 7 => 1 })
    ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: @day, rate: 1.1)

    empty = series(to: @day + 6)
    assert_equal 20_000, empty.net[@day + 6]
    assert_equal 0, empty.lines.find { |line| line.account_id == euros.id }.amount
    assert_empty empty.disclosures

    funded = series(to: @day + 7)
    assert_nil funded.net[@day + 7]
    assert_equal @day + 7, funded.disclosures.sole.date
  end

  test "a zero foreign balance is still a record and a transfer in transit needs its own rate" do
    bank = zakat_account("Bank", owner: @josh, currency: "EUR", balances: { @day => 0 })
    assert_equal 0, series(to: @day).net[@day]

    savings = zakat_account("Savings", owner: @josh, currency: "EUR", balances: { @day + 1 => 100 })
    transfer_between(bank, savings, 100, sent_on: @day, arrived_on: @day + 1)
    assert_nil series(to: @day).net[@day]
  end

  private
    def series(to:, from: nil)
      board = Zakat::AccountBoard.new(@josh, setting: @josh.zakat_setting!)
      Zakat::WealthSeries.new(board: board, currency: "USD", from: from, to: to)
    end

    def transfer_between(from, to, amount, sent_on:, arrived_on:)
      outflow = from.entries.create!(date: sent_on, amount: amount, currency: from.currency, name: "To savings", entryable: Transaction.new)
      inflow = to.entries.create!(date: arrived_on, amount: -amount, currency: to.currency, name: "From checking", entryable: Transaction.new)
      Transfer.create!(outflow_transaction: outflow.entryable, inflow_transaction: inflow.entryable, status: "confirmed")
    end
end
