# A family's Zakat on one date, joined from the engine (Phase 1), the stored
# inputs (Phase 2) and the family's own records (Phase 3):
#
#   profile -> Zakat year -> wealth series -> nisab for each day
#           -> hawl tracker -> calculator on `as_of`
#
# The Zakat year is the one ending on the next anniversary of the profile's
# date, on or after `as_of`. Wealth is read from the year's first day to
# `as_of`, so on the anniversary itself the year is complete and the amount is
# due; on any other day it is a projection of what would be due if the year
# ended today.
#
# Nothing is stored: every call reads the current balances, prices and
# payments, so the result follows added, edited, deleted and imported entries.
# Family#zakat_assessment caches the result until the family's data changes.
#
# `accounts` limits the assessment to a scope of the family's accounts: a
# viewer's assessment covers only the accounts they may see, as the rest of
# Sure does, so a private account's balance never shows in another member's
# figure.
class Zakat::Assessment
  # status: :not_set_up, :missing_price, :invalid_price, :below_nisab,
  # :hawl_incomplete or :due.
  #
  # Amounts are Money in `currency`, or nil when they cannot be worked out
  # (not set up, or no usable metal price). `price_problem_on` is the first
  # day without a usable price when the status is about the price, and
  # `price_fetch` the Zakat::MetalPriceFetcher::Outcome of the attempt to
  # fetch it, when one was made and failed.
  Result = Data.define(
    :status, :as_of, :currency, :options, :anniversary_date, :year_start, :due_date, :hawl,
    :lines, :net, :nisab, :price_per_gram, :price_problem_on, :amount_if_due, :due, :paid, :remaining,
    :steps, :events, :warnings, :needs_review, :accounts, :months, :price_fetch
  ) do
    def initialize(price_fetch: nil, **rest)
      super
    end

    def set_up?
      status != :not_set_up
    end

    def due?
      status == :due
    end

    def price_problem?
      %i[missing_price invalid_price].include?(status)
    end

    def days_left
      hawl&.days_left(as_of)
    end
  end

  # An account whose automatic treatment the user should confirm.
  Review = Data.define(:account_id, :account_name, :treatment)

  # How one active account counts: Zakat::AccountClassifier's result, with
  # what the treatment form needs. percent is nil for a debt.
  AccountTreatment = Data.define(:account_id, :account_name, :liability, :treatment, :default_treatment, :kind,
                                 :percent, :rule_key, :source, :needs_review, :chosen_percent)

  # kind: :hawl_started_after_anniversary, :payments_not_converted, or a
  # Zakat::WealthSeries warning kind.
  Warning = Data.define(:kind, :account_id, :account_name, :date) do
    def initialize(kind:, account_id: nil, account_name: nil, date: nil)
      super
    end
  end

  attr_reader :family, :as_of, :options, :profile, :accounts

  def initialize(family, as_of: Date.current, profile: family.zakat_profile, accounts: family.accounts, **options)
    @family = family
    @as_of = as_of
    @options = Zakat::Rules.resolve_options(options)
    @profile = profile
    @accounts = accounts
  end

  def result
    @result ||= set_up? ? assessed_result : not_set_up_result
  end

  def set_up?
    profile.present? && profile.anniversary_date.present?
  end

  def currency
    family.primary_currency_code
  end

  def calendar
    Zakat::Rules.calendar_for(options[:calendar])
  end

  def due_date
    calendar.next_anniversary(from: as_of, anchor: profile.anniversary_date)
  end

  # The first day of the Zakat year that ends on `due_date`.
  def year_start
    calendar.previous_anniversary(from: due_date - 1, anchor: profile.anniversary_date)
  end

  def series
    @series ||= Zakat::WealthSeries.new(family, from: year_start, to: as_of, profile: profile, accounts: accounts)
  end

  def price_series
    @price_series ||= Zakat::NisabLookup.new(family, metal: options[:nisab_metal]).price_series(from: year_start, to: as_of)
  end

  def tracker
    @tracker ||= Zakat::HawlTracker.new(
      wealth_by_date: series.net_by_date,
      price_by_date: price_series,
      method: options[:hawl_method],
      calendar: calendar,
      nisab_metal: options[:nisab_metal],
      anniversary: profile.anniversary_date
    )
  end

  def calculator
    @calculator ||= Zakat::Calculator.new(
      lines: series.on(as_of).lines,
      price_per_gram: price_on(as_of),
      hawl: tracker.hawl_on(as_of),
      as_of: as_of,
      currency: currency,
      **options
    )
  end

  # The latest price on or before the date, in the family currency.
  def price_on(date)
    latest = price_series.keys.select { |known| known <= date }.max
    latest && price_series[latest]
  end

  private
    def assessed_result
      status = assessed_status
      priced = !%i[missing_price invalid_price].include?(status)
      due = priced ? calculator.due : nil

      Result.new(
        status: status,
        as_of: as_of,
        currency: currency,
        options: options,
        anniversary_date: profile.anniversary_date,
        year_start: year_start,
        due_date: due_date,
        hawl: tracker.hawl_on(as_of),
        lines: calculator.lines,
        net: calculator.net,
        nisab: priced ? calculator.nisab.amount : nil,
        price_per_gram: priced ? calculator.price_per_gram : nil,
        price_problem_on: price_problem_on(status),
        amount_if_due: priced ? calculator.amount_if_due : nil,
        due: due,
        paid: paid,
        remaining: due && paid ? [ due - paid, zero ].max : nil,
        steps: calculator.steps,
        events: tracker.events,
        warnings: warnings,
        needs_review: needs_review,
        accounts: account_treatments,
        months: priced ? Zakat::MonthlyBreakdown.new(self).rows : []
      )
    end

    def not_set_up_result
      Result.new(
        status: :not_set_up, as_of: as_of, currency: currency, options: options,
        anniversary_date: profile&.anniversary_date, year_start: nil, due_date: nil, hawl: nil,
        lines: [], net: nil, nisab: nil, price_per_gram: nil, price_problem_on: nil,
        amount_if_due: nil, due: nil, paid: nil, remaining: nil, steps: [], events: [],
        warnings: [], needs_review: needs_review, accounts: account_treatments, months: []
      )
    end

    # A price that was missing earlier in the year stops the hawl there, even
    # if today's price is fine, so the tracker is checked before the calculator.
    def assessed_status
      if tracker.withheld?
        tracker.withheld_reason.to_s.start_with?("invalid") ? :invalid_price : :missing_price
      else
        calculator.status
      end
    end

    def price_problem_on(status)
      return nil unless %i[missing_price invalid_price].include?(status)

      tracker.withheld_on || as_of
    end

    # Zakat already paid for this year's due date (R12). Never subtracted
    # from wealth: the payment has already left the accounts.
    def paid
      return @paid if defined?(@paid)

      @paid = family.zakat_payments.for_hawl(due_date).total_in(currency)
    rescue Money::ConversionError
      @paid = nil
    end

    def warnings
      list = series.warnings.map do |warning|
        Warning.new(kind: warning.kind, account_id: warning.account_id, account_name: warning.account_name, date: warning.date)
      end

      hawl = tracker.hawl_on(as_of)
      list << Warning.new(kind: :hawl_started_after_anniversary, date: hawl.start_date) if hawl && hawl.start_date > year_start
      list << Warning.new(kind: :payments_not_converted, date: due_date) if paid.nil?
      list
    end

    def needs_review
      account_treatments.select(&:needs_review).map do |account|
        Review.new(account_id: account.account_id, account_name: account.account_name, treatment: account.treatment)
      end
    end

    def account_treatments
      @account_treatments ||= begin
        classifier = Zakat::AccountClassifier.new(profile: profile)

        accounts.where(status: "active").includes(:accountable, :zakat_account_setting).order(:name).map do |account|
          classification = classifier.classify(account)

          AccountTreatment.new(
            account_id: account.id,
            account_name: account.name,
            liability: account.liability?,
            treatment: classification.treatment,
            default_treatment: classifier.default_treatment(account).to_sym,
            kind: classification.kind,
            percent: classification.percent,
            rule_key: classification.rule_key,
            source: classification.source,
            needs_review: classification.needs_review,
            chosen_percent: account.zakat_account_setting&.zakatable_percent
          )
        end
      end
    end

    def zero
      Money.new(0, currency)
    end
end
