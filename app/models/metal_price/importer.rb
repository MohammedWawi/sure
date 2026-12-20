# Fills the stored prices of one metal over a date range from the provider.
#
# Fetch missing edges and gaps too long to cover with a previous close.
# A new series needs a lookback for weekends and market holidays.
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
    @start_date = start_date.to_date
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
      first = [ start_date - MetalPrice::MAX_CARRY_DAYS, earliest_available ].compact.max
      last = end_date.on_weekend? ? end_date.prev_weekday : end_date
      return [] if first > last

      dates = MetalPrice.for_metal(metal).where(currency: "USD", date: first..last).order(:date).pluck(:date)
      return [ first..last ] if dates.empty?

      ranges = []
      ranges << (first..dates.first.prev_weekday) if dates.first > start_date && first <= dates.first.prev_weekday
      dates.each_cons(2) do |before, after|
        if after - before > MetalPrice::MAX_CARRY_DAYS + 1
          ranges << (before.next_weekday..after.prev_weekday)
        end
      end
      ranges << (dates.last.next_weekday..last) if dates.last < last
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
