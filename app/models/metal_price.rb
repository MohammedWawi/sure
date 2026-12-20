# A day's gold or silver price per gram, from the metal price provider
# (Provider::MetalPriceConcept). Shared by every family, like ExchangeRate:
# nobody enters these by hand.
class MetalPrice < ApplicationRecord
  METALS = %w[gold silver].freeze
  MAX_CARRY_DAYS = 7

  validates :metal, inclusion: { in: METALS }
  validates :date, :currency, presence: true
  validates :price_per_gram, numericality: { greater_than: 0 }
  validates :date, uniqueness: { scope: %i[metal currency] }

  scope :for_metal, ->(metal) { where(metal: metal.to_s) }

  class << self
    def provider
      Provider::Registry.for_concept(:metal_prices).get_provider(:yahoo_finance)
    rescue Provider::Registry::Error
      nil
    end

    # Two closes eight days apart leave seven dates to carry forward.
    def gap?(earlier, later)
      later - earlier > MAX_CARRY_DAYS + 1
    end

    def import_range(metal:, start_date:, end_date:, &on_failure)
      MetalPrice::Importer.new(metal: metal, start_date: start_date, end_date: end_date).import(&on_failure)
    end

    # { date => BigDecimal price per gram } for the stored prices from the
    # latest one on or before `from` up to `to`. Callers carry a price
    # forward over the days between two of them, as markets close on
    # weekends and holidays.
    def series(metal:, from:, to:, currency: "USD")
      prices = for_metal(metal).where(currency: currency)
      first_date = prices.where(date: ..from).maximum(:date) || from
      prices.where(date: first_date..to).order(:date).pluck(:date, :price_per_gram).to_h
    end
  end
end
