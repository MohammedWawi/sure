# One person's Zakat choices (BR2, BR4, BR7, BR15). Zakat is worked out for
# each person on their own, so nothing here is shared with the family.
class ZakatSetting < ApplicationRecord
  NISAB_METALS = %w[gold silver].freeze
  YEAR_TYPES = %w[lunar solar].freeze
  # continuous: wealth at or above nisab every day of the hawl (BR5).
  # start_end: compared with nisab on the first and last day only (BR7).
  HAWL_METHODS = %w[continuous start_end].freeze
  # end_value: Zakat on what is held when the hawl completes.
  # minimum: Zakat on the lowest amount held during the hawl.
  ZAKAT_BASES = %w[end_value minimum].freeze
  # Who shares a shared account equally (BR14): its owner and the members
  # who count it in their finances, or its owner and everyone it is shared
  # with.
  OWNERSHIP_BASES = %w[finance_members all_members].freeze

  belongs_to :user

  validates :nisab_metal, inclusion: { in: NISAB_METALS }
  validates :year_type, inclusion: { in: YEAR_TYPES }
  validates :hawl_method, inclusion: { in: HAWL_METHODS }
  validates :zakat_base, inclusion: { in: ZAKAT_BASES }
  validates :ownership_basis, inclusion: { in: OWNERSHIP_BASES }
  validate :currency_is_known

  normalizes :currency, with: ->(value) { value.presence&.upcase }

  after_commit :evaluate_later, if: :enabled?

  # The currency every amount is converted into before it is added up (BR15):
  # the person's choice, else the family's.
  def calculation_currency
    currency.presence || user.family.primary_currency_code
  end

  def rate
    Zakat::RATES.fetch(year_type.to_sym)
  end

  def nisab_grams
    Zakat::NISAB_GRAMS.fetch(nisab_metal.to_sym)
  end

  # The choices an evaluation was made with, kept beside its result.
  def snapshot
    { "nisab_metal" => nisab_metal, "year_type" => year_type, "hawl_method" => hawl_method, "zakat_base" => zakat_base,
      "ownership_basis" => ownership_basis, "currency" => calculation_currency, "rate" => rate.to_s }
  end

  def evaluate_later
    ZakatEvaluationJob.perform_later(user)
  end

  private
    def currency_is_known
      return if currency.blank?

      Money::Currency.new(currency)
    rescue Money::Currency::UnknownCurrencyError
      errors.add(:currency, :inclusion, value: currency)
    end
end
