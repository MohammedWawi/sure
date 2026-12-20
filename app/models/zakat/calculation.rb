# One member's result from the stored daily series. No provider calls or
# writes. Monthly estimates and the final result share a single hawl walk.
class Zakat::Calculation
  def initialize(setting:, wealth:, nisab:)
    @setting = setting
    @wealth = wealth
    @nisab = nisab
    @as_of = wealth.to
  end

  def attributes
    {
      status: status, as_of: as_of, currency: wealth.currency,
      wealth: wealth.net[as_of], nisab: nisab.nisab[as_of], price_per_gram: nisab.price_per_gram[as_of],
      settings: setting.snapshot.merge(
        "metal_price_on" => nisab.metal_price_on&.iso8601,
        "transfer_adjustment" => wealth.transfer_adjustment,
        "historical_account_ids" => wealth.historical_account_ids.presence
      ).compact,
      lines: wealth.lines.map(&:to_h),
      disclosures: disclosures, months: months
    }
  end

  def hawls
    tracker.hawls
  end

  private
    attr_reader :setting, :wealth, :nisab, :as_of

    def disclosures
      gaps = (wealth.disclosures + nisab.disclosures).map(&:to_h)
      start = setting.hawl_start_on
      if start && wealth.counted_accounts? && (wealth.net[start].nil? || nisab.nisab[start].nil?)
        gaps << { kind: :missing_start_history, date: start }
      end
      gaps
    end

    def status
      return "no_accounts" unless wealth.counted_accounts?
      return "missing_data" if wealth.net[as_of].nil? || nisab.nisab[as_of].nil?
      return "hawl_running" if hawls.last&.running?

      "below_nisab"
    end

    def tracker
      @tracker ||= Zakat::HawlTracker.new(
        dates: wealth.dates, wealth: wealth.net, nisab: nisab.nisab, hawl_method: setting.hawl_method,
        year_type: setting.year_type, zakat_base: setting.zakat_base, estimate_on: month_ends
      )
    end

    def month_ends
      return [] unless wealth.first_date

      @month_ends ||= 11.downto(0).map { |i| [ (as_of << i).end_of_month, as_of ].min }
        .select { |date| date >= wealth.first_date }
    end

    def months
      month_ends.map do |date|
        { month: date.beginning_of_month, date: date, wealth: wealth.net[date],
          nisab: nisab.nisab[date], zakat: tracker.estimates[date] }
      end
    end
end
