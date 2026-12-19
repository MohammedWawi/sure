# Imports only what the same counted balances and transfers need. No
# provider calls are made by the daily walk itself.
class Zakat::MarketData
  def initialize(wealth:, metal:)
    @wealth = wealth
    @metal = metal
  end

  def import!
    from = @wealth.first_date
    return unless from

    MetalPrice.import_range(metal: @metal, start_date: from, end_date: @wealth.to) do |error|
      raise error || Provider::Error.new("Metal price import failed")
    end
    # The metal quote is always in USD, even if every account is local.
    (@wealth.currencies | [ "USD" ]).excluding(@wealth.currency).each do |currency|
      ExchangeRate.import_provider_rates(from: currency, to: @wealth.currency, start_date: from, end_date: @wealth.to)
    rescue => e
      DebugLogEntry.capture(
        category: "exchange_rates", level: "warn", source: self.class.name, user: @wealth.board.user,
        provider_key: ExchangeRate.provider_name, message: "Zakat exchange rate import failed (#{e.class})",
        metadata: { from: currency, to: @wealth.currency, start_date: from.to_s, end_date: @wealth.to.to_s }
      )
    end
  end
end
