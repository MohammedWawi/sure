# Fills in a metal price the assessment is missing, so a family does not have
# to type gold and silver prices by hand (R1a).
#
# Sure's exchange-rate provider quotes gold and silver as the ISO currencies
# XAU and XAG, priced per troy ounce. The quote for the family currency on the
# date is divided into grams and saved as a ZakatMetalPrice with
# source "provider", so the next visit reads it from the table and asks the
# provider nothing. An XAU or XAG rate already stored in exchange_rates for
# the day or the few days before it is used first, with no provider at all.
# The keyless fallback provider publishes central-bank reference rates only,
# which have no metals, so it is never asked.
#
# A quote is only used on or after its own date: a price dated after the day
# asked for would let a later price set an earlier day's nisab, so it is
# treated as no quote and the day stays unpriced.
#
# A failed fetch is remembered for an hour, so a page view does not ask the
# provider again on every reload; a retry from the page asks at once.
class Zakat::MetalPriceFetcher
  TROY_OUNCE_GRAMS = BigDecimal("31.1034768")
  CURRENCY_CODES = { gold: "XAU", silver: "XAG" }.freeze
  MAX_FETCHES = 3
  FAILURE_MEMO_TTL = 1.hour

  # status: :saved (a new price is in the table), :present (one already was),
  # :no_provider (none set up that quotes metals), :unavailable (the provider
  # answered without a usable price) or :skipped (a recent failure, not
  # retried). price is the ZakatMetalPrice for :saved and :present.
  Outcome = Data.define(:status, :metal, :currency, :date, :price) do
    def saved?
      status == :saved
    end

    def priced?
      %i[saved present].include?(status)
    end

    def retryable?
      %i[unavailable skipped].include?(status)
    end
  end

  attr_reader :family, :metal

  def initialize(family, metal: Zakat::Rules::DEFAULT_OPTIONS[:nisab_metal])
    @family = family
    @metal = Zakat::Rules.validate_option!(:nisab_metal, metal)
  end

  def currency
    family.primary_currency_code
  end

  # Fetches the price `result` says is missing and yields for a fresh result,
  # a few times over in case an earlier day is missing too. Returns the last
  # result; when a fetch fails it carries the outcome in `price_fetch` so the
  # page can say what is missing and offer a retry.
  def complete(result)
    MAX_FETCHES.times do
      return result unless result.status == :missing_price

      outcome = fetch(result.price_problem_on)
      return result.with(price_fetch: outcome) unless outcome.saved?

      result = yield
    end

    result
  end

  # The price per gram of the metal in the family currency on `date`, from
  # the table, a stored rate or the provider. Never raises for a provider
  # problem. A saved price keeps the date of its quote, on or before `date`.
  def fetch(date, force: false)
    existing = prices.find_by(date: date, currency: currency)
    return outcome(:present, date, existing) if existing

    stored = stored_quote(date)
    return outcome(:saved, stored.date, save(stored)) if stored

    return outcome(:no_provider, date) unless provider
    return outcome(:skipped, date) if !force && Rails.cache.read(failure_key(date))

    rate = provider_quote(date)
    return remember_failure(date) unless rate

    outcome(:saved, rate.date, save(rate))
  end

  private
    def prices
      family.zakat_metal_prices.for_metal(metal)
    end

    def provider
      return @provider if defined?(@provider)

      @provider = ExchangeRate.fallback_provider? ? nil : ExchangeRate.provider
    end

    def from_currency
      CURRENCY_CODES.fetch(metal)
    end

    # A positive stored rate for one troy ounce in the family currency, dated
    # on `date` or in the few days before it (the last trading day).
    def stored_quote(date)
      ExchangeRate.where(from_currency: from_currency, to_currency: currency, date: (date - ExchangeRate::NEAREST_RATE_LOOKBACK_DAYS)..date)
        .where("rate > 0").order(date: :desc).first
    end

    # The provider's positive rate for one troy ounce, if dated on or before
    # `date`; a provider can answer with the nearest trading day.
    def provider_quote(date)
      response = provider.fetch_exchange_rate(from: from_currency, to: currency, date: date)
      rate = response.success? ? response.data : nil
      return nil unless rate && ExchangeRate.valid_rate?(rate.rate)
      return nil if rate.date.to_date > date

      rate
    end

    def save(rate)
      date = rate.date.to_date
      prices.create!(date: date, currency: currency, price_per_gram: rate.rate.to_d / TROY_OUNCE_GRAMS, source: "provider")
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
      prices.find_by!(date: date, currency: currency)
    end

    def remember_failure(date)
      Rails.cache.write(failure_key(date), true, expires_in: FAILURE_MEMO_TTL)
      outcome(:unavailable, date)
    end

    def failure_key(date)
      "zakat/metal_price_fetch_failed/#{family.id}/#{metal}/#{currency}/#{date.iso8601}"
    end

    def outcome(status, date, price = nil)
      Outcome.new(status: status, metal: metal, currency: currency, date: date, price: price)
    end
end
