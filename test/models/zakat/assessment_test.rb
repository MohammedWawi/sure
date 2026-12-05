require "test_helper"

class Zakat::AssessmentTest < ActiveSupport::TestCase
  # A lunar Zakat year from 1 March 2025 ends 354 days later, on 18 February 2026.
  ANNIVERSARY = Date.new(2025, 3, 1)
  DUE_DATE = Date.new(2026, 2, 18)

  setup do
    @family = families(:empty)
    @profile = @family.create_zakat_profile!(anniversary_date: ANNIVERSARY)
    @family.zakat_metal_prices.create!(date: Date.new(2025, 1, 1), metal: "gold", price_per_gram: 100, currency: "USD")
    @checking = create_account("Checking", Depository.new)
    add_balance(@checking, Date.new(2025, 1, 1), 10_000)
  end

  test "on the anniversary, after a full year above nisab, Zakat is due on the full balance" do
    result = assess(DUE_DATE)

    assert_equal :due, result.status
    assert result.due?
    assert_equal [ ANNIVERSARY, DUE_DATE, DUE_DATE ], [ result.year_start, result.due_date, result.hawl.end_date ]
    assert_equal ANNIVERSARY, result.hawl.start_date
    assert_equal [ usd(10_000), usd(8_500), usd(100) ], [ result.net, result.nisab, result.price_per_gram ]
    assert_equal usd(250), result.due
    assert_equal [ usd(0), usd(250) ], [ result.paid, result.remaining ]
    assert_equal [ "Checking" ], result.lines.map(&:label)
    assert_equal :due, result.steps.last.key
    assert_empty result.warnings
  end

  test "during the year the amount is a projection with the days left" do
    result = assess(Date.new(2025, 12, 1))

    assert_equal :hawl_incomplete, result.status
    assert_equal [ usd(0), usd(250) ], [ result.due, result.amount_if_due ]
    assert_equal DUE_DATE, result.due_date
    assert_equal (DUE_DATE - Date.new(2025, 12, 1)).to_i, result.days_left
  end

  test "the day after the anniversary starts the next Zakat year" do
    result = assess(DUE_DATE + 1)

    assert_equal [ DUE_DATE, DUE_DATE + 354 ], [ result.year_start, result.due_date ]
    assert_equal :hawl_incomplete, result.status
  end

  test "payments recorded for the year are shown against what is due" do
    @family.zakat_payments.create!(paid_on: DUE_DATE - 5, hawl_due_date: DUE_DATE, amount: 100, currency: "USD")
    @family.zakat_payments.create!(paid_on: DUE_DATE - 400, hawl_due_date: DUE_DATE - 354, amount: 999, currency: "USD")

    result = assess(DUE_DATE)

    assert_equal [ usd(250), usd(100), usd(150) ], [ result.due, result.paid, result.remaining ]
    assert_equal usd(10_000), result.net
  end

  test "a family without a profile, or without an anniversary, is not set up" do
    @profile.update!(anniversary_date: nil)
    assert_equal :not_set_up, assess(DUE_DATE).status

    @profile.destroy!
    result = Zakat::Assessment.new(@family.reload, as_of: DUE_DATE).result

    assert_equal :not_set_up, result.status
    assert_not result.set_up?
    assert_nil result.due
  end

  test "with no gold price the estimate is withheld and names the first day without one" do
    @family.zakat_metal_prices.destroy_all

    result = assess(DUE_DATE)

    assert_equal :missing_price, result.status
    assert result.price_problem?
    assert_equal ANNIVERSARY, result.price_problem_on
    assert_nil result.due
    assert_nil result.amount_if_due
    assert_empty result.months
  end

  test "a price that starts after the year began still withholds the estimate" do
    @family.zakat_metal_prices.update_all(date: Date.new(2025, 6, 1))

    result = assess(DUE_DATE)

    assert_equal [ :missing_price, ANNIVERSARY ], [ result.status, result.price_problem_on ]
  end

  test "the user's nisab metal is used" do
    result = assess(DUE_DATE, nisab_metal: :silver)

    assert_equal :missing_price, result.status

    @family.zakat_metal_prices.create!(date: Date.new(2025, 1, 1), metal: "silver", price_per_gram: 1, currency: "USD")
    result = assess(DUE_DATE, nisab_metal: :silver)

    assert_equal [ :due, usd(595) ], [ result.status, result.nisab ]
  end

  test "a dip below nisab breaks a majority hawl but not a Hanafi one" do
    add_balance(@checking, Date.new(2025, 7, 1), 4_000)
    add_balance(@checking, Date.new(2025, 7, 2), 10_000)

    majority = assess(DUE_DATE)
    hanafi = assess(DUE_DATE, hawl_method: :hanafi)

    assert_equal :hawl_incomplete, majority.status
    assert_equal Date.new(2025, 7, 2), majority.hawl.start_date
    assert_equal [ :hawl_started_after_anniversary ], majority.warnings.map(&:kind)
    assert_equal [ :due, usd(250) ], [ hanafi.status, hanafi.due ]
  end

  test "below nisab on the anniversary nothing is due" do
    add_balance(@checking, DUE_DATE, 5_000)

    result = assess(DUE_DATE)

    assert_equal [ :below_nisab, usd(0) ], [ result.status, result.due ]
  end

  test "a solar year uses its own rate and anniversary" do
    result = assess(Date.new(2026, 3, 1), calendar: :solar)

    assert_equal [ :due, Date.new(2026, 3, 1) ], [ result.status, result.due_date ]
    assert_equal usd(10_000) * Zakat::Rules::SOLAR_RATE, result.due
  end

  test "a solar anniversary on 29 February is assessed on the 29th in a leap year" do
    @profile.update!(anniversary_date: Date.new(2024, 2, 29))
    add_balance(@checking, Date.new(2024, 1, 1), 10_000)

    result = assess(Date.new(2028, 2, 29), calendar: :solar)

    assert_equal [ Date.new(2027, 2, 28), Date.new(2028, 2, 29) ], [ result.year_start, result.due_date ]
    assert_equal [ :due, Date.new(2028, 2, 29) ], [ result.status, result.hawl.end_date ]
  end

  test "an accounts scope limits the figure and the treatments to those accounts" do
    create_account("Savings", Depository.new).then { |savings| add_balance(savings, Date.new(2025, 1, 1), 6_000) }

    everything = assess(DUE_DATE)
    only_checking = Zakat::Assessment.new(@family.reload, as_of: DUE_DATE, accounts: @family.accounts.where(id: @checking.id)).result

    assert_equal [ usd(16_000), usd(10_000) ], [ everything.net, only_checking.net ]
    assert_equal [ "Checking", "Savings" ], everything.accounts.map(&:account_name)
    assert_equal [ "Checking" ], only_checking.accounts.map(&:account_name)
    assert_equal [ "Checking" ], only_checking.lines.map(&:label)
  end

  test "debts and account treatments come through from the wealth series" do
    card = create_account("Credit card", CreditCard.new)
    add_balance(card, Date.new(2025, 1, 1), 1_000)

    result = assess(DUE_DATE)

    assert_equal [ usd(9_000), usd(225) ], [ result.net, result.due ]
  end

  test "accounts whose treatment needs confirming are listed" do
    other = create_account("Gold coins", OtherAsset.new)

    result = assess(DUE_DATE)

    assert_equal [ [ other.id, "Gold coins", :exempt ] ], result.needs_review.map { |review| [ review.account_id, review.account_name, review.treatment ] }
  end

  test "the monthly breakdown has a row for each month-end with the set-aside" do
    add_balance(@checking, Date.new(2025, 5, 31), 6_000)
    add_balance(@checking, Date.new(2025, 6, 1), 12_000)

    months = assess(Date.new(2026, 3, 1), calendar: :solar).months
    may, june = months.values_at(2, 3)

    assert_equal 12, months.size
    assert_equal Date.new(2025, 3, 31), months.first.date
    assert_equal [ usd(6_000), usd(0), :below_nisab, false ], [ may.net, may.zakat_if_due_today, may.reason, may.above_nisab ]
    assert_equal [ usd(12_000), nil ], [ june.net, june.reason ]
    assert_equal usd(12_000) * Zakat::Rules::SOLAR_RATE, june.zakat_if_due_today
    assert_equal june.zakat_if_due_today / 12, june.monthly_set_aside
  end

  test "the monthly breakdown stops at the assessment date" do
    assert_equal [ Date.new(2025, 3, 31), Date.new(2025, 4, 30) ], assess(Date.new(2025, 5, 15)).months.map(&:date)
  end

  test "Family#zakat_assessment uses the user's choices" do
    user = users(:empty)
    user.update!(preferences: (user.preferences || {}).merge("zakat_calendar" => "solar", "zakat_hawl_method" => "hanafi"))

    result = @family.zakat_assessment(as_of: DUE_DATE, user: user)

    assert_equal({ calendar: :solar, hawl_method: :hanafi, nisab_metal: :gold }, result.options)
    assert_equal({ calendar: :lunar, hawl_method: :majority, nisab_metal: :gold }, @family.zakat_assessment(as_of: DUE_DATE, user: nil).options)
  end

  test "the cache key changes when a sync completes or a Zakat input changes" do
    options = Zakat::Rules::DEFAULT_OPTIONS
    key = -> { @family.reload.zakat_assessment_cache_key(DUE_DATE, options) }
    keys = [ key.call ]

    @family.update_column(:latest_sync_completed_at, Time.current)
    keys << key.call
    @family.zakat_metal_prices.create!(date: Date.new(2025, 8, 1), metal: "gold", price_per_gram: 105, currency: "USD")
    keys << key.call
    @profile.update!(debt_rule: "full")
    keys << key.call
    @checking.create_zakat_account_setting!(treatment: "cash")
    keys << key.call
    @family.zakat_payments.create!(paid_on: DUE_DATE, hawl_due_date: DUE_DATE, amount: 10, currency: "USD")
    keys << key.call

    assert_equal keys.size, keys.uniq.size
    assert_not_equal key.call, @family.zakat_assessment_cache_key(DUE_DATE, options.merge(calendar: :solar))
    assert_not_equal key.call, @family.zakat_assessment_cache_key(DUE_DATE + 1, options)
  end

  private
    def assess(as_of, **options)
      Zakat::Assessment.new(@family.reload, as_of: as_of, **options).result
    end

    def create_account(name, accountable)
      @family.accounts.create!(name: name, accountable: accountable, balance: 0, currency: "USD")
    end

    def add_balance(account, date, amount)
      account.balances.create!(date: date, currency: "USD", balance: amount, start_cash_balance: amount)
    end

    def usd(amount)
      Money.new(amount, "USD")
    end
end
