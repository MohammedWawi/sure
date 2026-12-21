# Walks a person's daily net zakatable wealth against each day's nisab and
# returns every hawl in order (BR3–BR10, BR21).
#
# - A hawl starts on the first day wealth is at or above nisab (BR3) and is
#   due one lunar or solar year later (BR4).
# - :continuous: wealth must stay at or above nisab every day (BR5); one day
#   below breaks the hawl, and a new one starts when wealth reaches nisab
#   again (BR6).
# - :start_end: only the first and last day are compared with nisab (BR7),
#   but losing everything (wealth at zero or below) breaks the hawl.
# - Nisab is read every day, so a price change alone can start or break a
#   hawl (BR8), and a hawl completes on its date whether or not anything
#   happened that day (BR9). The next hawl starts on the day one completes
#   when wealth is still at or above nisab (BR10).
# - Both methods need known wealth each day and nisab at both endpoints.
#   Only continuous checks require nisab between those dates (BR22).
#
# Zakat on a hawl is its rate times its base: the wealth on the last day
# (:end_value) or the lowest wealth during the hawl (:minimum). A running
# hawl reports what would be due if it ended on the last day walked.
class Zakat::HawlTracker
  Hawl = Data.define(
    :status, :started_on, :ends_on, :stopped_on, :stop_reason,
    :start_wealth, :start_nisab, :stop_wealth, :stop_nisab,
    :minimum_wealth, :minimum_on, :latest_wealth, :base, :rate, :zakat_amount
  ) do
    def running? = status == :running
    def completed? = status == :completed
    def broken? = status == :broken
  end

  METHODS = %i[continuous start_end].freeze
  BASES = %i[end_value minimum].freeze

  attr_reader :dates, :wealth, :nisab, :hawl_method, :year_type, :zakat_base

  # dates: every day to walk, in order. wealth and nisab: { date => BigDecimal
  # or nil }, nil meaning unknown.
  def initialize(dates:, wealth:, nisab:, hawl_method: :continuous, year_type: :lunar, zakat_base: :end_value, estimate_on: [])
    @dates = dates
    @wealth = wealth
    @nisab = nisab
    @hawl_method = hawl_method.to_sym
    @year_type = year_type.to_sym
    @zakat_base = zakat_base.to_sym
    @estimates = estimate_on.index_with(nil)

    raise ArgumentError, "unknown hawl method #{hawl_method}" unless METHODS.include?(@hawl_method)
    raise ArgumentError, "unknown zakat base #{zakat_base}" unless BASES.include?(@zakat_base)
    raise ArgumentError, "unknown year type #{year_type}" unless Zakat::RATES.key?(@year_type)
  end

  def hawls
    @hawls ||= walk
  end

  # What would be due if the current hawl ended on each requested day?
  # Unknown days stay nil. A known day below nisab has a zero estimate.
  def estimates
    hawls
    @estimates
  end

  def rate
    Zakat::RATES.fetch(year_type)
  end

  private
    def walk
      finished = []
      current = nil

      dates.each do |date|
        held = wealth[date]
        threshold = nisab[date]
        known = !held.nil? && !threshold.nil?
        completed_today = nil

        if current
          needs_nisab = hawl_method == :continuous || date >= current.ends_on
          if held.nil? || (needs_nisab && threshold.nil?)
            finished << current.stop(date, :missing_data, held, threshold)
            current = nil
            next
          end

          current.observe(date, held, threshold)

          if date >= current.ends_on
            if held >= threshold
              completed_today = current.complete
              finished << completed_today
              current = nil
            else
              reason = hawl_method == :start_end ? :below_nisab_at_end : :below_nisab
              finished << current.stop(date, reason, held, threshold)
              current = nil
            end
          elsif (reason = break_reason(held, threshold))
            finished << current.stop(date, reason, held, threshold)
            current = nil
          end
        end

        if current.nil? && known && held >= threshold
          current = Running.new(date, Zakat.hawl_end(date, year_type), held, threshold)
        end

        # On a completion date the next hawl starts too. Use the one ending
        # today, before the minimum resets for the new year.
        if known && @estimates.key?(date)
          period = completed_today || current
          @estimates[date] = period ? period.to_hawl(zakat_base: zakat_base, rate: rate).zakat_amount : 0
        end
      end

      hawls = finished + [ current ].compact
      hawls.map { |hawl| hawl.to_hawl(zakat_base: zakat_base, rate: rate) }
    end

    def break_reason(held, threshold)
      case hawl_method
      when :continuous then :below_nisab if held < threshold
      when :start_end then :wealth_gone unless held.positive?
      end
    end

    # A hawl while it is being walked.
    class Running
      attr_reader :ends_on

      def initialize(date, ends_on, held, threshold)
        @started_on = date
        @ends_on = ends_on
        @start_wealth = held
        @start_nisab = threshold
        @latest_nisab = threshold
        @minimum_wealth = held
        @minimum_on = date
        @latest_wealth = held
        @status = :running
      end

      def observe(date, held, threshold)
        @latest_wealth = held
        @latest_nisab = threshold
        return unless held < @minimum_wealth

        @minimum_wealth = held
        @minimum_on = date
      end

      def complete
        @status = :completed
        self
      end

      def stop(date, reason, held, threshold)
        @status = :broken
        @stopped_on = date
        @stop_reason = reason
        @stop_wealth = held
        @stop_nisab = threshold
        self
      end

      def to_hawl(zakat_base:, rate:)
        base = zakat_base == :minimum ? @minimum_wealth : @latest_wealth
        base = [ base, BigDecimal("0") ].max
        # Keep the base projection for a running hawl. Without today's nisab
        # neither the monthly estimate nor the current estimate is available.
        below_nisab = @latest_nisab && @latest_wealth < @latest_nisab
        amount = below_nisab ? 0 : (base * rate).round(4)

        Zakat::HawlTracker::Hawl.new(
          status: @status, started_on: @started_on, ends_on: @ends_on, stopped_on: @stopped_on, stop_reason: @stop_reason,
          start_wealth: @start_wealth, start_nisab: @start_nisab, stop_wealth: @stop_wealth, stop_nisab: @stop_nisab,
          minimum_wealth: @minimum_wealth, minimum_on: @minimum_on, latest_wealth: @latest_wealth,
          base: base, rate: rate, zakat_amount: amount
        )
      end
    end
    private_constant :Running
end
