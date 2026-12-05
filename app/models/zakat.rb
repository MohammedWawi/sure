# Zakat on a person's wealth, worked out from their Sure records.
#
# docs/zakat/RULES.md lists the business rules (BR1–BR22) and where each one
# is applied. The pieces:
#
# - ZakatSetting: one person's choices (nisab metal, year, hawl method,
#   zakat base, currency, ownership basis).
# - ZakatAccountChoice: whether, and how much, an account counts for them.
# - Zakat::WealthSeries -> Zakat::NisabSeries -> Zakat::HawlTracker: the daily
#   walk over their whole history.
# - ZakatEvaluation / ZakatHawl: the stored result, refreshed after every sync
#   and once a day (ZakatEvaluationJob, ZakatDailyEvaluationJob).
module Zakat
  NISAB_GRAMS = { gold: BigDecimal("85"), silver: BigDecimal("595") }.freeze

  # 2.5% of a lunar year's wealth; a solar year is about 11 days longer, so
  # its rate is raised in proportion (365.25 / 354.37 × 2.5%).
  RATES = { lunar: BigDecimal("0.025"), solar: BigDecimal("0.02577") }.freeze

  LUNAR_YEAR_DAYS = 354

  # The day a hawl that starts on `date` completes.
  def self.hawl_end(date, year_type)
    year_type.to_sym == :solar ? date + 1.year : date + LUNAR_YEAR_DAYS
  end
end
