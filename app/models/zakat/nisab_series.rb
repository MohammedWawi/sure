# The nisab on every day (BR3, BR8): the weight of the chosen metal times
# that day's price per gram from the provider, converted from US dollars at
# that day's rate (BR16). Markets close on weekends and holidays, so a price
# carries forward for up to a week. With no usable quote or conversion
# rate into the calculation currency, the nisab is unknown (BR22).
class Zakat::NisabSeries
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

        if date - known_dates[position] > MetalPrice::MAX_CARRY_DAYS
          @first_expired_on ||= date
          next nil
        end

        rate = rates.rate("USD", date)
        rate && (prices[known_dates[position]] * rate)
      end
    end
  end

  def metal_price_on
    prices.keys.last if price_per_gram[to]
  end

  def disclosures
    price_per_gram
    list = []
    first_price = prices.keys.first
    if first_price.nil? || first_price > from
      list << Disclosure.new(kind: :missing_metal_price, account_id: nil, account_name: metal, date: first_price)
    end

    # On the first usable quote date only the conversion can be missing.
    if first_price
      date = [ from, first_price ].max
      if price_per_gram[date].nil?
        list << Disclosure.new(kind: :missing_exchange_rate, account_id: nil, account_name: metal, date: date)
      end
    end

    if @first_expired_on
      list << Disclosure.new(kind: :metal_price_gap, account_id: nil, account_name: metal, date: @first_expired_on)
    end
    if @used_previous_close && metal_price_on
      list << Disclosure.new(kind: :stale_metal_price, account_id: nil, account_name: metal, date: metal_price_on)
    end
    list
  end

  private
    def prices
      @prices ||= MetalPrice.series(metal: metal, from: from, to: to)
        .reject { |date, _| date < from - MetalPrice::MAX_CARRY_DAYS }
    end

    def rates
      @rates ||= Zakat::RateTable.new(from: "USD", to: currency, through: to)
    end
end
