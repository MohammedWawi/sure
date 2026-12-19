# Fills the stored prices of one metal over a date range from the provider.
#
# Only the days before the earliest stored price and after the latest one are
# asked for, so the daily run and each evaluation fetch at most a few days.
# The days between two stored prices are market holidays, not gaps to fill.
# Nothing older than the provider keeps is asked for; those days stay
# without a price and are disclosed.
# A failed request is logged and imports nothing. Callers can distinguish
# it from a successful response with no trading days via the block.
class MetalPrice::Importer
  attr_reader :metal, :start_date, :end_date

  def initialize(metal:, start_date:, end_date:, provider: MetalPrice.provider)
    @metal = metal.to_s
    @end_date = end_date.to_date
    @provider = provider
    @start_date = [ [ start_date.to_date, earliest_available ].compact.max, @end_date ].min
  end

  # The number of prices stored.
  def import(&on_failure)
    if @provider.nil?
      on_failure&.call(Provider::Error.new("No metal price provider"))
      return 0
    end

    ranges_to_fetch.sum { |range| fetch_and_store(range, &on_failure) }
  end

  private
    def earliest_available
      return unless @provider.respond_to?(:max_history_days)

      Date.current - @provider.max_history_days + 1
    end

    def ranges_to_fetch
      stored = MetalPrice.for_metal(metal).where(currency: "USD")
      earliest = stored.minimum(:date)
      latest = stored.maximum(:date)
      return [ start_date..end_date ] if earliest.nil?

      ranges = []
      ranges << (start_date..(earliest - 1)) if start_date < earliest
      # Daily futures bars have no weekend close. Once Friday is stored,
      # changing a hawl date over the weekend needs no new quote.
      last_session = end_date.on_weekend? ? end_date.prev_weekday : end_date
      ranges << ((latest + 1)..last_session) if last_session > latest
      ranges
    end

    def fetch_and_store(range)
      response = @provider.fetch_metal_prices(metal: metal, start_date: range.begin, end_date: range.end)

      unless response.success?
        report_failure(range, response.error)
        yield(response.error) if block_given?
        return 0
      end

      rows = response.data.select { |price| price.currency == "USD" && price.price_per_gram.to_d.positive? }.map do |price|
        { metal: metal, date: price.date, price_per_gram: price.price_per_gram, currency: price.currency,
          source: @provider.class.name.demodulize.underscore, created_at: Time.current, updated_at: Time.current }
      end
      return 0 if rows.empty?

      MetalPrice.upsert_all(rows, unique_by: %i[metal currency date])
      rows.size
    end

    def report_failure(range, error)
      message = "Metal price import failed for #{metal} #{range.begin}..#{range.end}: #{error&.message}"
      Rails.logger.warn(message)
      DebugLogEntry.capture(
        category: "metal_prices", level: "warn", message: message, source: self.class.name, provider: @provider,
        metadata: { metal: metal, start_date: range.begin.to_s, end_date: range.end.to_s }
      )
    end
end
