# An estimate for each month-end of the Zakat year so far (Phase 4.3): the net
# zakatable wealth on that day, that day's nisab, the Zakat that would be due
# if the year ended then, and a monthly set-aside of one twelfth of it.
#
# It is a planning aid only. Zakat is assessed once, on the anniversary
# (R1); a month below nisab shows nothing due, with the reason.
class Zakat::MonthlyBreakdown
  # reason: nil, :below_nisab or :missing_price. nisab is nil without a price.
  Row = Data.define(:date, :net, :nisab, :above_nisab, :zakat_if_due_today, :monthly_set_aside, :reason)

  def initialize(assessment)
    @assessment = assessment
  end

  def rows
    month_ends.map { |date| row_for(date) }
  end

  private
    attr_reader :assessment

    def month_ends
      last = [ assessment.as_of, assessment.due_date ].min
      (assessment.year_start..last).select { |date| date == date.end_of_month }
    end

    def row_for(date)
      net = assessment.series.on(date).net
      price = assessment.price_on(date)
      nisab = Zakat::Nisab.price_status(price) == :ok ? Zakat::Nisab.new(metal: assessment.options[:nisab_metal], price_per_gram: price).amount : nil
      above = nisab.present? && net >= nisab
      zakat = above ? net * rate : Money.new(0, assessment.currency)

      Row.new(
        date: date,
        net: net,
        nisab: nisab,
        above_nisab: above,
        zakat_if_due_today: zakat,
        monthly_set_aside: zakat / 12,
        reason: nisab.nil? ? :missing_price : (above ? nil : :below_nisab)
      )
    end

    def rate
      Zakat::Rules.rate_for(assessment.options[:calendar])
    end
end
