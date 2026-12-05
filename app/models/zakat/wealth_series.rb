# The daily net zakatable wealth of a family, read from Sure's materialized
# balances (one row per account per day), so it follows every added, edited,
# deleted or imported entry without storing anything of its own.
#
# For each day from `from` to `to`:
#
# - Only active accounts are read, each classified by Zakat::AccountClassifier.
#   Exempt accounts (home, car, rental property, unclassified) are left out.
# - A day with no balance row uses the account's last known balance, as the
#   balance sheet does. Before an account's first balance it counts nothing.
# - Investments are split (R2, R5): the cash part counts in full, the holdings
#   at the account's percentage. Retirement accounts (R6) count the whole
#   balance at the percentage the owner could take out.
# - Debts follow the family's debt rule (R10). Under "twelve_months" a loan
#   counts at most twelve monthly payments; when the payment is unknown the
#   full balance is used and a warning is added. Under "none" debts are left
#   out before any conversion, so a debt in another currency never warns
#   about a missing rate it does not need.
# - Amounts are converted to the family currency at that day's rate (the
#   latest stored rate on or before the day). An account with no rate is left
#   out of that day and a warning is added, rather than guessed.
#
# Each day is a list of Zakat::Line plus its net, ready for Zakat::Calculator,
# and #net_by_date is the wealth series Zakat::HawlTracker reads.
class Zakat::WealthSeries
  Day = Data.define(:date, :lines, :net)

  # kind: :missing_exchange_rate or :unknown_monthly_payment. date is the
  # first day it applied.
  Warning = Data.define(:kind, :account_id, :account_name, :date)

  BalanceRow = Data.define(:date, :total, :cash, :non_cash)

  INVESTMENT_TREATMENTS = %i[investment_full investment_partial].freeze

  attr_reader :family, :from, :to, :profile, :currency, :accounts

  # `accounts` is the scope of the family's accounts to read, by default all
  # of them; a viewer's assessment passes the accounts they may see.
  def initialize(family, from:, to:, profile: family.zakat_profile, accounts: family.accounts)
    raise ArgumentError, "from must be on or before to" if from > to

    @family = family
    @from = from
    @to = to
    @profile = profile || ZakatProfile.new(family: family)
    @currency = family.primary_currency_code
    @accounts = accounts
  end

  # { date => Day } for every day in the range.
  def days
    @days ||= build
  end

  # { date => { lines:, net: } }
  def by_date
    days.transform_values { |day| { lines: day.lines, net: day.net } }
  end

  # { date => Money }, the series for Zakat::HawlTracker.
  def net_by_date
    days.transform_values(&:net)
  end

  def on(date)
    days[date]
  end

  def warnings
    days
    @warnings.values
  end

  private
    def build
      @warnings = {}
      accounts = counted_accounts
      balances = balance_rows(accounts.map(&:first))
      rates = exchange_rates(accounts.map { |account, _| account.currency })

      (from..to).to_h do |date|
        lines = accounts.flat_map { |account, result| lines_for(account, result, balances[account.id]&.at(date), rates, date) }
        net = lines.sum(zero) { |line| line.asset? ? line.amount : -line.amount }

        [ date, Day.new(date: date, lines: lines, net: net) ]
      end
    end

    def counted_accounts
      classifier = Zakat::AccountClassifier.new(profile: profile)

      accounts.where(status: "active").includes(:accountable, :zakat_account_setting).order(:name).filter_map do |account|
        result = classifier.classify(account)
        next if result.kind == :exempt
        next if result.kind == :debt && profile.debt_rule == "none"

        [ account, result ]
      end
    end

    def lines_for(account, result, row, rates, date)
      return [] if row.nil?

      rate = rates.fetch(account.currency).at(date)
      if rate.nil?
        warn(:missing_exchange_rate, account, date)
        return []
      end

      convert = ->(amount) { Money.new(amount * rate, currency) }
      result.kind == :debt ? debt_lines(account, result, row, convert, date) : asset_lines(account, result, row, convert)
    end

    def asset_lines(account, result, row, convert)
      share = result.percent / 100

      if INVESTMENT_TREATMENTS.include?(result.treatment)
        [ line(account, convert.(row.cash), :cash, :cash_part),
          line(account, convert.(row.non_cash * share), result.rule_key, :holdings_part) ].compact
      else
        [ line(account, convert.(row.total * share), result.rule_key, nil) ].compact
      end
    end

    def debt_lines(account, result, row, convert, date)
      owed = row.total
      return [] unless owed.positive?

      case profile.debt_rule
      when "full" then [ deduction(account, convert.(owed), :full_balance) ]
      else
        return [ deduction(account, convert.(owed), :full_balance) ] if result.treatment == :debt_short_term

        payment = monthly_payment(account)
        if payment
          [ deduction(account, convert.([ owed, payment * 12 ].min), :twelve_months_of_payments) ]
        else
          warn(:unknown_monthly_payment, account, date)
          [ deduction(account, convert.(owed), :full_balance) ]
        end
      end
    end

    # A negative asset balance (an overdraft) lowers wealth like a debt.
    def line(account, amount, rule_key, note)
      return nil if amount.zero?

      kind = amount.negative? ? :deduction : :asset
      Zakat::Line.new(label: account.name, amount: amount.abs, kind: kind, rule_key: rule_key, note: note, source: account.id)
    end

    def deduction(account, amount, note)
      Zakat::Line.new(label: account.name, amount: amount, kind: :deduction, rule_key: :debts, note: note, source: account.id)
    end

    # In the account's currency, or nil when Sure cannot work it out.
    def monthly_payment(account)
      @monthly_payments ||= {}
      return @monthly_payments[account.id] if @monthly_payments.key?(account.id)

      payment = account.accountable.respond_to?(:monthly_payment) ? account.accountable.monthly_payment : nil
      @monthly_payments[account.id] = payment&.amount&.positive? ? payment.amount : nil
    end

    def warn(kind, account, date)
      @warnings[[ kind, account.id ]] ||= Warning.new(kind: kind, account_id: account.id, account_name: account.name, date: date)
    end

    def zero
      Money.new(0, currency)
    end

    # { account_id => DailyLookup } with each account's balances in its own
    # currency: the rows inside the range plus the last one before it.
    def balance_rows(accounts)
      return {} if accounts.empty?

      columns = %w[balances.account_id balances.date balances.end_balance balances.end_cash_balance balances.end_non_cash_balance]
      scope = Balance.joins(:account).where(account_id: accounts.map(&:id)).where("balances.currency = accounts.currency")

      before = scope.where(date: ...from).order(Arel.sql("balances.account_id, balances.date DESC"))
                    .pluck(Arel.sql("DISTINCT ON (balances.account_id) balances.account_id"), *columns.drop(1).map { |column| Arel.sql(column) })
      inside = scope.where(date: from..to).pluck(*columns.map { |column| Arel.sql(column) })

      (before + inside).group_by(&:first).transform_values do |rows|
        DailyLookup.new(rows.map { |_, date, total, cash, non_cash| [ date, BalanceRow.new(date:, total:, cash:, non_cash:) ] })
      end
    end

    # { currency => DailyLookup of rates to the family currency }.
    def exchange_rates(currencies)
      currencies.uniq.to_h do |from_currency|
        next [ from_currency, ConstantLookup.new(1) ] if from_currency == currency

        scope = ExchangeRate.where(from_currency: from_currency, to_currency: currency).where("exchange_rates.rate > 0")
        before = scope.where(date: ...from).order(date: :desc).limit(1).pluck(:date, :rate)
        inside = scope.where(date: from..to).pluck(:date, :rate)

        [ from_currency, DailyLookup.new(before + inside) ]
      end
    end

    # The value on a date is the latest one on or before it.
    class DailyLookup
      def initialize(pairs)
        sorted = pairs.sort_by(&:first)
        @dates = sorted.map(&:first)
        @values = sorted.map(&:last)
      end

      def at(date)
        index = @dates.bsearch_index { |known| known > date }
        index = index.nil? ? @dates.size - 1 : index - 1
        index.negative? ? nil : @values[index]
      end
    end

    class ConstantLookup
      def initialize(value)
        @value = value
      end

      def at(_date)
        @value
      end
    end

    private_constant :DailyLookup, :ConstantLookup
end
