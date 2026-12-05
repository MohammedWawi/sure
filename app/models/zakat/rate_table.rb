# Stored exchange rates into one currency, for walking day by day: the rate on
# a date is the latest stored one on or before it (BR16). Reads the table
# only; Zakat::MarketData imports what is missing beforehand.
class Zakat::RateTable
  def initialize(from:, to:, through:)
    @to = to
    @rates = Hash.new { |hash, key| hash[key] = [] }

    currencies = Array(from).uniq - [ to ]
    return if currencies.empty?

    ExchangeRate.where(from_currency: currencies, to_currency: to, date: ..through).where("rate > 0")
      .order(:date).pluck(:from_currency, :date, :rate)
      .each { |currency, date, rate| @rates[currency] << [ date, rate.to_d ] }
  end

  # The rate from `currency` on `date`, or nil when none is stored on or
  # before it.
  def rate(currency, date)
    return BigDecimal("1") if currency == @to

    series = @rates[currency]
    index = series.bsearch_index { |(rate_date, _)| rate_date > date }
    position = index.nil? ? series.size - 1 : index - 1
    position.negative? ? nil : series[position].last
  end
end
