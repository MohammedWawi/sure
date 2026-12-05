# Evaluates one person's Zakat over their whole history and stores the result
# as their ZakatEvaluation (BR1, BR12):
#
#   settings + account board -> wealth series ┐
#                         metal prices -> nisab series -> hawl tracker -> stored hawls
#
# With `import: true` the prices and rates it needs are imported first
# (Zakat::MarketData); the jobs pass it, tests usually do not.
class Zakat::Evaluator
  attr_reader :user, :as_of

  def initialize(user, as_of: Date.current)
    @user = user
    @as_of = as_of
  end

  def evaluate!(import: false)
    market_data.import! if import

    ZakatEvaluation.transaction do
      evaluation = user.zakat_evaluation || user.build_zakat_evaluation
      evaluation.update!(attributes)
      evaluation.hawls.delete_all
      ZakatHawl.insert_all!(hawl_rows(evaluation)) if tracker_hawls.any?
      evaluation.hawls.reset
      evaluation
    end
  end

  def setting
    @setting ||= user.zakat_setting!
  end

  def board
    @board ||= Zakat::AccountBoard.new(user, setting: setting)
  end

  def currency
    setting.calculation_currency
  end

  def wealth
    @wealth ||= Zakat::WealthSeries.new(board: board, currency: currency, to: as_of)
  end

  def nisab
    @nisab ||= Zakat::NisabSeries.new(metal: setting.nisab_metal, grams: setting.nisab_grams, currency: currency,
                                      from: wealth.first_date || as_of, to: as_of)
  end

  def tracker_hawls
    @tracker_hawls ||= if wealth.dates.empty?
      []
    else
      Zakat::HawlTracker.new(dates: wealth.dates, wealth: wealth.net, nisab: nisab.nisab, hawl_method: setting.hawl_method,
                             year_type: setting.year_type, zakat_base: setting.zakat_base).hawls
    end
  end

  def status
    return "no_accounts" if wealth.dates.empty?
    return "hawl_running" if tracker_hawls.last&.running?
    return "missing_data" if wealth.net[as_of].nil? || nisab.nisab[as_of].nil?

    "below_nisab"
  end

  # An estimate for each of the last 12 months: the Zakat that would be due
  # if a hawl completed on the month's last day (or today, for this month).
  # Zero below nisab; nil where wealth or nisab is unknown.
  def months
    return [] if wealth.dates.empty?

    first_month = [ wealth.dates.first, as_of << 11 ].max.beginning_of_month
    (first_month..as_of).map(&:beginning_of_month).uniq.map do |month|
      date = [ month.end_of_month, as_of ].min
      amount, threshold = wealth.net[date], nisab.nisab[date]
      zakat = if amount && threshold
        amount >= threshold && amount.positive? ? amount * setting.rate : 0
      end
      { month: month, date: date, wealth: amount, nisab: threshold, zakat: zakat&.round(4) }
    end
  end

  private
    def market_data
      Zakat::MarketData.new(board: board, currency: currency, metal: setting.nisab_metal, to: as_of)
    end

    def attributes
      {
        status: status,
        as_of: as_of,
        currency: currency,
        wealth: wealth.net[as_of],
        nisab: nisab.nisab[as_of],
        price_per_gram: nisab.price_per_gram[as_of],
        settings: setting.snapshot,
        lines: wealth.lines.map { |line| line.to_h.transform_values { |value| value.is_a?(Numeric) ? value.to_s : value } },
        disclosures: (wealth.disclosures + nisab.disclosures).map { |disclosure| disclosure.to_h.transform_values(&:to_s) },
        months: months.map { |month| month.transform_values { |value| value&.to_s } },
        evaluated_at: Time.current
      }
    end

    def hawl_rows(evaluation)
      now = Time.current
      tracker_hawls.each_with_index.map do |hawl, index|
        hawl.to_h.merge(status: hawl.status.to_s, stop_reason: hawl.stop_reason&.to_s, position: index,
                        zakat_evaluation_id: evaluation.id, created_at: now, updated_at: now)
      end
    end
end
