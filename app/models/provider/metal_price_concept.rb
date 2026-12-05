# A provider of daily gold and silver prices, read by MetalPrice::Importer for
# the Zakat nisab. Prices are per gram of pure metal.
module Provider::MetalPriceConcept
  extend ActiveSupport::Concern

  TROY_OUNCE_GRAMS = BigDecimal("31.1034768")

  Price = Data.define(:metal, :date, :price_per_gram, :currency)

  # Every trading day from start_date to end_date, oldest first.
  def fetch_metal_prices(metal:, start_date:, end_date:)
    raise NotImplementedError, "Subclasses must implement #fetch_metal_prices"
  end
end
