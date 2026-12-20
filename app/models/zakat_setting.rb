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

  # Only the date is stored. A blank date means automatic. The submitted
  # radio choice distinguishes a reset from an incomplete manual entry.
  attr_writer :hawl_start_mode

  def hawl_start_mode
    @hawl_start_mode || (hawl_start_on_before_type_cast.present? ? "manual" : "automatic")
  end

  before_validation :apply_hawl_start_mode
  validates :hawl_start_mode, inclusion: { in: %w[automatic manual] }
  validates :hawl_start_on, presence: true, if: -> { hawl_start_mode == "manual" }
  validates :hawl_start_on, comparison: { less_than_or_equal_to: -> { Date.current } }, allow_nil: true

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
      "ownership_basis" => ownership_basis, "currency" => calculation_currency, "rate" => rate.to_s,
      "lunar_calendar" => ("civil_tabular" if year_type == "lunar"), "hawl_start_on" => hawl_start_on&.iso8601 }.compact
  end

  def evaluate_later
    ZakatEvaluationJob.perform_later(user)
  end

  # Compare when attempts began. A late failure must not hide a more recent
  # success. A lost job also needs a way out of the waiting state.
  def evaluation_state(result)
    finished = [ evaluation_failed_at, result&.evaluated_at ].compact.max
    if evaluation_requested_at && (!finished || evaluation_requested_at > finished)
      return evaluation_requested_at > 2.minutes.ago ? :pending : :delayed
    end
    return :failed if evaluation_failed_at && (!result || evaluation_failed_at > result.evaluated_at)
    return :empty unless result

    result.outdated? ? :outdated : :ready
  end

  private
    def apply_hawl_start_mode
      self.hawl_start_on = nil if @hawl_start_mode == "automatic"
    end

    def currency_is_known
      return if currency.blank?

      Money::Currency.new(currency)
    rescue Money::Currency::UnknownCurrencyError
      errors.add(:currency, :inclusion, value: currency)
    end
end
