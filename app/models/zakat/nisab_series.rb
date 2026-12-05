# The nisab on every day (BR3, BR8): the weight of the chosen metal times
# that day's price per gram from the provider, converted from US dollars at
# that day's rate (BR16). Markets close on weekends and holidays, so a price
# carries forward to the next one. Before the first stored price, or with no
# rate into the calculation currency, the nisab is unknown (BR22).
class Zakat::NisabSeries
  # A price this many days old on the last day is disclosed as stale: the
  # provider has not answered for a while.
  STALE_AFTER_DAYS = 7

  Disclosure = Zakat::WealthSeries::Disclosure

  attr_reader :metal, :grams, :currency, :from, :to

  def initialize(metal:, grams:, currency:, from:, to:)
    @metal = metal.to_s
    @grams = grams
    @currency = currency
    @from = from
    @to = to
  end

  # { date => BigDecimal or nil }
  def nisab
    @nisab ||= price_per_gram.transform_values { |price| price && (price * grams).round(4) }
  end

  # { date => BigDecimal or nil }, per gram in the calculation currency.
  def price_per_gram
    @price_per_gram ||= begin
      known_dates = prices.keys
      position = -1

      (from..to).index_with do |date|
        position += 1 while position + 1 < known_dates.size && known_dates[position + 1] <= date
        next nil if position.negative?

        rate = rates.rate("USD", date)
        rate && (prices[known_dates[position]] * rate)
      end
    end
  end

  def disclosures
    list = []
    missing = price_per_gram.select { |_, price| price.nil? }.keys
    if missing.any?
      if prices.keys.first.nil? || missing.first < prices.keys.first
        # Prices start later than the history: name the day they start.
        list << Disclosure.new(kind: :missing_metal_price, account_id: nil, account_name: metal, date: prices.keys.first)
      else
        list << Disclosure.new(kind: :missing_exchange_rate, account_id: nil, account_name: metal, date: missing.first)
      end
    end

    latest = prices.keys.select { |date| date <= to }.max
    if latest && (to - latest).to_i > STALE_AFTER_DAYS
      list << Disclosure.new(kind: :stale_metal_price, account_id: nil, account_name: metal, date: latest)
    end
    list
  end

  private
    def prices
      @prices ||= MetalPrice.series(metal: metal, from: from, to: to)
    end

    def rates
      @rates ||= Zakat::RateTable.new(from: "USD", to: currency, through: to)
    end
end
