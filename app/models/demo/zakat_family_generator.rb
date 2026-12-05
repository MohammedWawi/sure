# A small family built to show the Zakat page: cash in two currencies, a
# brokerage account, a 401(k), a home with its mortgage and a credit card,
# with two years of entries, so every rule the page applies has an account
# to apply it to. Everything is deterministic and offline: exchange rates and
# security prices are written here rather than fetched.
#
#   bin/rails zakat:demo            # or Demo::ZakatFamilyGenerator.new.generate!
#
# The Zakat year is set to end DAYS_TO_DUE_DATE days from today, so the page
# opens on a projection with days left.
class Demo::ZakatFamilyGenerator
  FAMILY_NAME = "Zakat Demo Family".freeze
  DEFAULT_EMAIL = "zakat@example.com".freeze
  HISTORY_YEARS = 2
  DAYS_TO_DUE_DATE = 45

  attr_reader :email, :today

  def initialize(email: DEFAULT_EMAIL, today: Date.current)
    @email = email
    @today = today
  end

  def generate!
    Family.transaction do
      @family = create_family_and_user!
      create_accounts!
      create_entries!
      create_market_data!
      create_zakat_inputs!
    end

    materialize_balances!
    @family
  end

  private
    attr_reader :family

    def start_date
      @start_date ||= (today - HISTORY_YEARS.years).beginning_of_month
    end

    def anniversary_date
      today + DAYS_TO_DUE_DATE - Zakat::Rules::LUNAR_YEAR_DAYS
    end

    def create_family_and_user!
      family = Family.create!(name: FAMILY_NAME, currency: "USD", locale: "en", country: "US", timezone: "America/New_York", date_format: "%Y-%m-%d")
      user = family.users.create!(
        email: email,
        first_name: "Amina",
        last_name: "Rahman",
        role: "admin",
        password: Rails.application.config_for(:demo).fetch(:password),
        onboarded_at: Time.current
      )
      user.update!(preferences: user.preferences.to_h.merge("preview_features_enabled" => true, "zakat_enabled" => true))
      family
    end

    def create_accounts!
      @checking = account!("Everyday Checking", Depository.new(subtype: "checking"))
      @savings = account!("High-Yield Savings", Depository.new(subtype: "savings"))
      @eur_savings = account!("Euro Savings", Depository.new(subtype: "savings"), currency: "EUR")
      @brokerage = account!("Brokerage", Investment.new(subtype: "brokerage"))
      @retirement = account!("401(k)", Investment.new(subtype: "401k"))
      @home = account!("Family Home", Property.new(subtype: "single_family_home"))
      @mortgage = account!("Home Mortgage", Loan.new(subtype: "mortgage", rate_type: "fixed", interest_rate: 5.5, term_months: 360,
                                                      start_date: start_date, initial_balance: 280_000))
      @credit_card = account!("Rewards Credit Card", CreditCard.new)
    end

    def account!(name, accountable, currency: "USD")
      family.accounts.create!(name: name, accountable: accountable, balance: 0, currency: currency)
    end

    def create_entries!
      opening!(@checking, 8_000)
      opening!(@savings, 12_000)
      opening!(@eur_savings, 6_000)
      opening!(@brokerage, 15_000)
      opening!(@retirement, 20_000)
      opening!(@mortgage, 280_000)
      opening!(@credit_card, 1_200)
      valuation!(@home, 350_000, today, kind: "current_anchor")

      each_month do |month|
        transaction!(@checking, -5_000, "Salary", month.change(day: 1))
        transaction!(@checking, 1_800, "Rent", month.change(day: 3))
        transaction!(@checking, 600, "Groceries", month.change(day: 15))
        transaction!(@savings, -800, "Savings deposit", month.change(day: 5))
        transaction!(@eur_savings, -500, "Euro savings deposit", month.change(day: 20)) if month.month % 3 == 0
        transaction!(@mortgage, -1_590, "Mortgage payment", month.change(day: 1))
        transaction!(@credit_card, 900, "Card purchases", month.change(day: 10))
        transaction!(@credit_card, -850, "Card payment", month.change(day: 25))
      end

      trade!(@brokerage, security("VTI", "Vanguard Total Stock Market ETF"), 50, 200, start_date + 7)
      trade!(@brokerage, security("VTI", "Vanguard Total Stock Market ETF"), 10, 215, start_date + 1.year)
      trade!(@retirement, security("BND", "Vanguard Total Bond Market ETF"), 150, 72, start_date + 10)
    end

    def each_month
      return enum_for(:each_month) unless block_given?

      month = start_date
      while month <= today
        yield month
        month = month.next_month
      end
    end

    def opening!(account, amount)
      valuation!(account, amount, start_date, kind: "opening_anchor")
    end

    def valuation!(account, amount, date, kind:)
      account.entries.create!(
        entryable: Valuation.new(kind: kind),
        amount: amount,
        name: kind == "opening_anchor" ? Valuation.build_opening_anchor_name(account.accountable_type) : Valuation.build_current_anchor_name(account.accountable_type),
        currency: account.currency,
        date: date
      )
    end

    # Positive amounts leave an asset account or add to a debt; negative
    # amounts are deposits and payments.
    def transaction!(account, amount, name, date)
      return if date > today || date < start_date

      account.entries.create!(entryable: Transaction.new, amount: amount, name: name, currency: account.currency, date: date)
    end

    def trade!(account, security, qty, price, date)
      account.entries.create!(
        entryable: Trade.new(security: security, qty: qty, price: price, currency: account.currency),
        amount: -(qty * price),
        name: "Buy #{qty} #{security.ticker}",
        currency: account.currency,
        date: date
      )
    end

    def security(ticker, name)
      Security.find_or_create_by!(ticker: ticker, exchange_operating_mic: nil) { |security| security.name = name; security.country_code = "US" }
    end

    # Monthly rates and prices, each a little higher than the last, so the
    # chart has a shape and the EUR account converts on every day.
    def create_market_data!
      each_month.with_index do |month, index|
        ExchangeRate.find_or_create_by!(from_currency: "EUR", to_currency: "USD", date: month) { |rate| rate.rate = 1.08 + (index * 0.002) }
        price!("VTI", month, 200 + (index * 1.5))
        price!("BND", month, 72 + (index * 0.2))
      end
    end

    def price!(ticker, date, price)
      security = Security.find_by!(ticker: ticker, exchange_operating_mic: nil)
      Security::Price.find_or_create_by!(security: security, date: date, currency: "USD") { |row| row.price = price }
    end

    def create_zakat_inputs!
      family.create_zakat_profile!(anniversary_date: anniversary_date, jewelry_rule: "exempt", debt_rule: "twelve_months")
      @retirement.create_zakat_account_setting!(treatment: "retirement_accessible", zakatable_percent: 60)

      [ [ anniversary_date, "gold", 120 ], [ today - 90, "gold", 126 ], [ anniversary_date, "silver", 1.4 ] ].each do |date, metal, price|
        family.zakat_metal_prices.create!(date: date, metal: metal, price_per_gram: price, currency: "USD", source: "manual")
      end
    end

    def materialize_balances!
      family.accounts.each do |account|
        Balance::Materializer.new(account, strategy: :forward).materialize_balances
      end
    end
end
