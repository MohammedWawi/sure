require "test_helper"

class Zakat::WealthSeriesTest < ActiveSupport::TestCase
  setup do
    @family = families(:empty)
    @from = Date.new(2026, 3, 1)
    @to = Date.new(2026, 3, 5)
  end

  test "two accounts add up, and a foreign account uses each day's rate" do
    checking = create_account("Checking", Depository.new)
    euros = create_account("Euro savings", Depository.new, currency: "EUR")
    add_balance(checking, @from, cash: 1_000)
    add_balance(euros, @from, cash: 500)
    ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: @from, rate: 1.1)
    ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: @from + 2, rate: 1.2)

    series = series_for

    assert_equal usd(1_550), series.on(@from).net
    assert_equal usd(1_550), series.on(@from + 1).net
    assert_equal usd(1_600), series.on(@from + 2).net
    assert_equal usd(600), series.on(@from + 2).lines.find { |line| line.label == "Euro savings" }.amount
    assert_empty series.warnings
  end

  test "a day without a balance row keeps the last known balance, including one from before the range" do
    checking = create_account("Checking", Depository.new)
    add_balance(checking, @from - 10, cash: 700)
    add_balance(checking, @from + 3, cash: 900)

    assert_equal [ 700, 700, 700, 900, 900 ].map { |amount| usd(amount) }, series_for.net_by_date.values
  end

  test "an account counts nothing before its first balance" do
    checking = create_account("Checking", Depository.new)
    add_balance(checking, @from + 2, cash: 300)

    series = series_for

    assert_equal usd(0), series.on(@from).net
    assert_empty series.on(@from).lines
    assert_equal usd(300), series.on(@from + 2).net
  end

  test "exempt and disabled accounts are left out" do
    checking = create_account("Checking", Depository.new)
    home = create_account("Home", Property.new)
    car = create_account("Car", Vehicle.new)
    closed = create_account("Old savings", Depository.new)
    [ [ checking, 1_000 ], [ home, 300_000 ], [ car, 20_000 ], [ closed, 5_000 ] ].each { |account, cash| add_balance(account, @from, cash:) }
    closed.disable!

    day = series_for.on(@from)

    assert_equal [ "Checking" ], day.lines.map(&:label)
    assert_equal usd(1_000), day.net
  end

  test "a liability is subtracted" do
    checking = create_account("Checking", Depository.new)
    card = create_account("Credit card", CreditCard.new)
    add_balance(checking, @from, cash: 2_000)
    add_balance(card, @from, cash: 450)

    day = series_for.on(@from)
    debt = day.lines.find(&:deduction?)

    assert_equal usd(1_550), day.net
    assert_equal [ "Credit card", usd(450), :debts, :full_balance ], [ debt.label, debt.amount, debt.rule_key, debt.note ]
  end

  test "an investment's cash counts in full and its holdings at the account's percentage" do
    brokerage = create_account("Brokerage", Investment.new(subtype: "brokerage"))
    brokerage.create_zakat_account_setting!(treatment: "investment_partial", zakatable_percent: 25)
    add_balance(brokerage, @from, cash: 1_000, non_cash: 8_000)

    day = series_for.on(@from)

    assert_equal usd(3_000), day.net
    assert_equal({ cash_part: [ :cash, usd(1_000) ], holdings_part: [ :shares, usd(2_000) ] },
                 day.lines.to_h { |line| [ line.note, [ line.rule_key, line.amount ] ] })
  end

  test "a fully counted investment counts its cash and holdings in full" do
    brokerage = create_account("Brokerage", Investment.new(subtype: "brokerage"))
    add_balance(brokerage, @from, cash: 1_000, non_cash: 8_000)

    assert_equal usd(9_000), series_for.on(@from).net
  end

  test "a retirement account counts its whole balance at the accessible percentage" do
    pension = create_account("401(k)", Investment.new(subtype: "401k"))
    pension.create_zakat_account_setting!(treatment: "retirement_accessible", zakatable_percent: 60)
    add_balance(pension, @from, cash: 2_000, non_cash: 8_000)

    line = series_for.on(@from).lines.sole

    assert_equal [ usd(6_000), :retirement, :asset ], [ line.amount, line.rule_key, line.kind ]
  end

  test "under the twelve-month rule a mortgage counts at most twelve monthly payments" do
    create_mortgage(rate_type: "fixed", owed: 500_000)

    debt = series_for.on(@from).lines.sole

    assert_equal [ usd(BigDecimal("2245.22") * 12), :twelve_months_of_payments ], [ debt.amount, debt.note ]
  end

  test "a loan smaller than twelve payments counts in full" do
    mortgage = create_mortgage(rate_type: "fixed", owed: 500_000)
    add_balance(mortgage, @from + 1, cash: 10_000)

    assert_equal usd(10_000), series_for.on(@from + 1).lines.sole.amount
  end

  test "a loan with no payment data counts in full with one warning" do
    mortgage = create_mortgage(rate_type: "variable", owed: 500_000)

    series = series_for
    debt = series.on(@from).lines.sole

    assert_equal [ usd(500_000), :full_balance ], [ debt.amount, debt.note ]
    assert_equal [ [ :unknown_monthly_payment, mortgage.id, @from ] ], series.warnings.map { |warning| [ warning.kind, warning.account_id, warning.date ] }
  end

  test "the full and none debt rules" do
    create_mortgage(rate_type: "fixed", owed: 500_000)
    card = create_account("Credit card", CreditCard.new)
    add_balance(card, @from, cash: 450)

    full = series_for(profile: ZakatProfile.new(family: @family, debt_rule: "full")).on(@from)
    none = series_for(profile: ZakatProfile.new(family: @family, debt_rule: "none")).on(@from)

    assert_equal usd(-500_450), full.net
    assert_equal usd(0), none.net
    assert_empty none.lines
  end

  test "under the none rule a foreign-currency debt needs no rate and gives no warning" do
    card = create_account("Euro card", CreditCard.new, currency: "EUR")
    add_balance(card, @from, cash: 450)

    none = series_for(profile: ZakatProfile.new(family: @family, debt_rule: "none"))
    full = series_for(profile: ZakatProfile.new(family: @family, debt_rule: "full"))

    assert_equal usd(0), none.on(@from).net
    assert_empty none.on(@from).lines
    assert_empty none.warnings
    assert_equal [ [ :missing_exchange_rate, card.id ] ], full.warnings.map { |warning| [ warning.kind, warning.account_id ] }
  end

  test "the family's saved profile is used by default" do
    @family.create_zakat_profile!(debt_rule: "none")
    card = create_account("Credit card", CreditCard.new)
    add_balance(card, @from, cash: 450)

    assert_equal usd(0), Zakat::WealthSeries.new(@family.reload, from: @from, to: @to).on(@from).net
  end

  test "an account with no exchange rate is left out with a warning instead of guessed" do
    checking = create_account("Checking", Depository.new)
    euros = create_account("Euro savings", Depository.new, currency: "EUR")
    add_balance(checking, @from, cash: 1_000)
    add_balance(euros, @from, cash: 500)

    series = series_for

    assert_equal usd(1_000), series.on(@from).net
    assert_equal [ [ :missing_exchange_rate, euros.id, @from ] ], series.warnings.map { |warning| [ warning.kind, warning.account_id, warning.date ] }
  end

  test "an overdrawn account lowers wealth" do
    checking = create_account("Checking", Depository.new)
    add_balance(checking, @from, cash: -200)

    line = series_for.on(@from).lines.sole

    assert_equal [ :deduction, usd(200) ], [ line.kind, line.amount ]
    assert_equal usd(-200), series_for.on(@from).net
  end

  test "the series feeds the hawl tracker" do
    checking = create_account("Checking", Depository.new)
    add_balance(checking, @from, cash: 10_000)
    series = series_for

    tracker = Zakat::HawlTracker.new(
      wealth_by_date: series.net_by_date,
      price_by_date: { @from => usd(100) }
    )

    assert_equal @from, tracker.hawl_start_date
    assert_equal({ lines: series.on(@from).lines, net: usd(10_000) }, series.by_date[@from])
  end

  test "the range must run forwards" do
    assert_raises(ArgumentError) { Zakat::WealthSeries.new(@family, from: @to, to: @from) }
  end

  private
    def series_for(profile: nil)
      Zakat::WealthSeries.new(@family, from: @from, to: @to, profile: profile || ZakatProfile.new(family: @family))
    end

    def create_account(name, accountable, currency: "USD")
      @family.accounts.create!(name: name, accountable: accountable, balance: 0, currency: currency)
    end

    def create_mortgage(rate_type:, owed:)
      loan = Loan.create!(subtype: "mortgage", interest_rate: 3.5, term_months: 360, rate_type: rate_type, initial_balance: owed)
      create_account("Mortgage", loan).tap { |account| add_balance(account, @from, cash: owed) }
    end

    def add_balance(account, date, cash:, non_cash: 0)
      account.balances.create!(date: date, currency: account.currency, balance: cash + non_cash,
                               start_cash_balance: cash, start_non_cash_balance: non_cash)
    end

    def usd(amount)
      Money.new(amount, "USD")
    end
end
