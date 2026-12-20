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

    used_previous_close = false
    MetalPrice.import_range(metal: @metal, start_date: from, end_date: @wealth.to) do |error|
      unless previous_close_covers_history?(from)
        raise error || Provider::Error.new("Metal price import failed")
      end
      used_previous_close = true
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
    used_previous_close
  end

  private
    # Only today's quote may be outstanding. Never bridge a failed
    # historical import or carry an older close across missing sessions.
    def previous_close_covers_history?(from)
      dates = MetalPrice.series(metal: @metal, from: from, to: @wealth.to).keys
      return false unless dates.include?(@wealth.to.prev_weekday)
      return false unless dates.first.between?(from - MetalPrice::MAX_CARRY_DAYS, from)

      dates.each_cons(2).none? { |earlier, later| MetalPrice.gap?(earlier, later) }
    end
end
