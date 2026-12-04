# Fills in a metal price the assessment is missing, so a family does not have
# to type gold and silver prices by hand (R1a).
#
# Sure's exchange-rate provider quotes gold and silver as the ISO currencies
# XAU and XAG, priced per troy ounce. The quote for the family currency on the
# date is divided into grams and saved as a ZakatMetalPrice with
# source "provider", so the next visit reads it from the table and asks the
# provider nothing. The keyless fallback provider publishes central-bank
# reference rates only, which have no metals, so with it nothing is asked.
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
  # the table or the provider. Never raises for a provider problem.
  def fetch(date, force: false)
    existing = prices.find_by(date: date, currency: currency)
    return outcome(:present, date, existing) if existing

    return outcome(:no_provider, date) unless provider
    return outcome(:skipped, date) if !force && Rails.cache.read(failure_key(date))

    rate = quote(date)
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

    # A positive rate for one troy ounce of the metal in the family currency,
    # dated on or shortly before `date`: the provider answers for the nearest
    # trading day. A rate a sync already stored for those days is reused.
    def quote(date)
      from = CURRENCY_CODES.fetch(metal)
      stored = ExchangeRate.where(from_currency: from, to_currency: currency, date: (date - ExchangeRate::NEAREST_RATE_LOOKBACK_DAYS)..date)
                 .where("rate > 0").order(date: :desc).first
      return stored if stored

      response = provider.fetch_exchange_rate(from: from, to: currency, date: date)
      rate = response.success? ? response.data : nil
      return nil unless rate && ExchangeRate.valid_rate?(rate.rate)

      rate.date.to_date > date ? rate.with(date: date) : rate
    end

    def save(rate)
      prices.create!(date: rate.date, currency: currency, price_per_gram: rate.rate.to_d / TROY_OUNCE_GRAMS, source: "provider")
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
      prices.find_by!(date: rate.date, currency: currency)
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
