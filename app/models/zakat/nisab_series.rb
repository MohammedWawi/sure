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

  def initialize(metal:, grams:, currency:, from:, to:, used_previous_close: false)
    @used_previous_close = used_previous_close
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

  def metal_price_on
    prices.keys.last if price_per_gram[to]
  end

  def disclosures
    list = []
    first_price = prices.keys.first
    if first_price.nil? || first_price > from
      list << Disclosure.new(kind: :missing_metal_price, account_id: nil, account_name: metal, date: first_price)
    end

    # Once a metal price exists, only a missing USD conversion can leave it unknown.
    if first_price
      date = [ from, first_price ].max
      if price_per_gram[date].nil?
        list << Disclosure.new(kind: :missing_exchange_rate, account_id: nil, account_name: metal, date: date)
      end
    end

    latest = prices.keys.last
    if latest && (@used_previous_close || (to - latest).to_i > STALE_AFTER_DAYS)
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
