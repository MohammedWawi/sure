require "test_helper"

class Demo::ZakatFamilyGeneratorTest < ActiveSupport::TestCase
  include ProviderTestHelper

  OTHER_DATE = Date.new(2024, 12, 1)

  setup do
    Security.stubs(:provider).returns(nil)
    ExchangeRate.stubs(:provider).returns(nil)
    @today = Date.new(2026, 12, 5)
    @email = "zakat-demo-test@example.com"
  end

  test "builds a family whose Zakat page has something to show for every rule" do
    store_eur_rates
    family = generate
    user = family.users.sole

    assert user.zakat_enabled?
    assert user.preview_features_enabled?
    assert_equal 8, family.accounts.count
    assert user.admin?, "an admin can change the family's Zakat settings"
    assert family.accounts.all? { |account| account.owned_by?(user) }, "the owner can change how each account counts"

    result = Zakat::Assessment.new(family, as_of: @today).result

    assert_equal :hawl_incomplete, result.status
    assert_equal @today + Demo::ZakatFamilyGenerator::DAYS_TO_DUE_DATE, result.due_date
    assert result.amount_if_due.positive?
    assert_empty result.warnings

    by_label = result.lines.group_by(&:label)
    assert by_label["Euro Savings"].sole.amount.positive?, "the EUR account converts at the stored rates"
    assert_equal %i[cash_part holdings_part], by_label["Brokerage"].map(&:note).sort
    assert_equal :twelve_months_of_payments, by_label["Home Mortgage"].sole.note
    assert_equal :retirement, by_label["401(k)"].sole.rule_key
    assert by_label["Rewards Credit Card"].sole.deduction?
    assert_nil by_label["Family Home"]
    month_ends = (result.year_start..@today).count { |date| date == date.end_of_month }
    assert_equal month_ends, result.months.size
    assert_operator result.months.size, :>=, 10
  end

  test "writes no exchange rates, and without stored ones the page says the EUR rate is missing" do
    family = assert_no_difference("ExchangeRate.count") { generate }

    result = Zakat::Assessment.new(family, as_of: @today).result

    assert_includes result.warnings.map(&:kind), :missing_exchange_rate
  end

  test "with a rate provider set up, a demo run leaves another family's EUR wealth and the stored rates alone" do
    other = family_with_euros
    use_rate_provider_quoting(1.10)

    generate

    assert_equal Money.new(120, "USD"), wealth_on(other, OTHER_DATE)
    assert_equal @rate_history_before, rate_history
  end

  test "with a rate provider set up, a failed demo run leaves another family's EUR wealth and the stored rates alone" do
    other = family_with_euros
    use_rate_provider_quoting(1.10)
    Balance::Materializer.any_instance.stubs(:materialize_balances).raises(RuntimeError, "materializer down")

    assert_raises(RuntimeError) { generate }

    assert_equal Money.new(120, "USD"), wealth_on(other, OTHER_DATE)
    assert_equal @rate_history_before, rate_history
  end

  test "existing securities and their price histories are left as they were" do
    vti = Security.create!(ticker: "VTI", name: "Vanguard Total Stock Market ETF")
    vti.prices.create!(date: Date.new(2025, 6, 2), price: 290, currency: "USD")
    bnd = Security.create!(ticker: "BND", name: "Vanguard Total Bond Market ETF")
    bnd.prices.create!(date: Date.new(2025, 6, 2), price: 73, currency: "USD")
    existing = Security.pluck(:id)
    history = -> { Security::Price.where(security_id: existing).order(:security_id, :date).pluck(:security_id, :date, :price, :currency) }
    before = history.call

    family = generate

    assert_equal before, history.call
    held = Holding.where(account: family.accounts).distinct.pluck(:security_id)
    assert held.any?
    assert_empty held & existing, "the demo holds only its own securities"
    assert Security.where(id: held).all?(&:offline?), "no provider is asked for the demo's prices"
  end

  test "a failed run keeps nothing, so the same email works again" do
    Balance::Materializer.any_instance.stubs(:materialize_balances).raises(RuntimeError, "materializer down")
    tables = [ "Family.count", "User.count", "Account.count", "Entry.count", "Security.count", "Security::Price.count", "ExchangeRate.count" ]

    assert_no_difference(tables) do
      assert_raises(RuntimeError) { generate }
    end

    Balance::Materializer.any_instance.unstub(:materialize_balances)
    family = generate

    assert_equal 1, User.where(email: @email).count
    assert_equal [ family ], Family.where(name: Demo::ZakatFamilyGenerator::FAMILY_NAME).to_a
    assert_equal 8, family.accounts.count
    assert family.accounts.all? { |account| account.balances.exists? }, "every account has its balances"
  end

  test "the rake task prints how to sign in" do
    require "rake"
    RakeTaskTestHelper.load_task("zakat:demo", "zakat")
    RakeTaskTestHelper.prepare("zakat:demo")

    output = nil
    ENV["ZAKAT_DEMO_EMAIL"] = "zakat-rake-test@example.com"
    begin
      output, = capture_io { Rake::Task["zakat:demo"].invoke }
    ensure
      ENV.delete("ZAKAT_DEMO_EMAIL")
    end

    assert_match(/8 accounts/, output)
    assert User.exists?(email: "zakat-rake-test@example.com")
  end

  private
    # A USD family holding €100 on OTHER_DATE, with a stored rate of 1.20 from
    # the day before, so its wealth that day is $120.
    def family_with_euros
      family = families(:empty)
      family.create_zakat_profile!(anniversary_date: OTHER_DATE)
      account = family.accounts.create!(name: "Euro savings", accountable: Depository.new, balance: 100, currency: "EUR")
      account.balances.create!(date: OTHER_DATE, balance: 100, cash_balance: 100, start_cash_balance: 100, currency: "EUR")
      ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: OTHER_DATE - 1, rate: 1.20)
      assert_equal Money.new(120, "USD"), wealth_on(family, OTHER_DATE)
      @rate_history_before = rate_history
      family
    end

    # A provider that would answer every EUR/USD question with `rate`, on the
    # date asked for, so any rate the demo fetched would show up in the table.
    def use_rate_provider_quoting(rate)
      provider = mock("exchange rate provider")
      provider.stubs(:fetch_exchange_rate).returns(provider_success_response(
        Provider::ExchangeRateConcept::Rate.new(date: OTHER_DATE, from: "EUR", to: "USD", rate: rate)
      ))
      provider.stubs(:fetch_exchange_rates).returns(provider_success_response(
        [ Provider::ExchangeRateConcept::Rate.new(date: OTHER_DATE, from: "EUR", to: "USD", rate: rate) ]
      ))
      ExchangeRate.stubs(:provider).returns(provider)
      ExchangeRate.stubs(:fallback_provider?).returns(false)
    end

    def wealth_on(family, date)
      Zakat::WealthSeries.new(family, from: date, to: date).on(date).net
    end

    def rate_history
      ExchangeRate.where(from_currency: "EUR", to_currency: "USD").order(:date).pluck(:date, :rate)
    end

    def generate
      Demo::ZakatFamilyGenerator.new(email: @email, today: @today).generate!
    end

    # Monthly EUR/USD rates, as an account sync would have stored them.
    def store_eur_rates
      month = (@today - Demo::ZakatFamilyGenerator::HISTORY_YEARS.years).beginning_of_month
      while month <= @today
        ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: month, rate: 1.08)
        month = month.next_month
      end
    end
end
