# Imports what an evaluation needs from the providers before it runs: the
# chosen metal's prices and the exchange rates into the person's calculation
# currency, from the start of their history to today. Each import asks only
# for the days not stored yet. A failure is logged by the importer and the
# evaluation discloses the gap (BR22).
class Zakat::MarketData
  def initialize(board:, currency:, metal:, to:)
    @board = board
    @currency = currency
    @metal = metal
    @to = to
  end

  def import!
    from = first_date
    return if from.nil?

    MetalPrice.import_range(metal: @metal, start_date: from, end_date: @to)
    currencies.each do |currency|
      ExchangeRate.import_provider_rates(from: currency, to: @currency, start_date: from, end_date: @to)
    rescue => e
      Rails.logger.warn("Zakat exchange rate import failed for #{currency}/#{@currency}: #{e.message}")
    end
  end

  private
    def account_ids
      @board.counted.map { |entry| entry.account.id }
    end

    def first_date
      Balance.where(account_id: account_ids).minimum(:date)
    end

    def currencies
      held = Balance.where(account_id: account_ids).distinct.pluck(:currency)
      ([ "USD", *held ] - [ @currency ]).uniq
    end
end
