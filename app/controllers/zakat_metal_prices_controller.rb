class ZakatMetalPricesController < ApplicationController
  before_action :require_preview_features!

  def create
    price = Current.family.zakat_metal_prices.new(price_params.merge(source: "manual"))

    if price.save
      redirect_to zakat_path, notice: t(".saved")
    else
      redirect_to zakat_path, alert: price.errors.full_messages.to_sentence
    end
  end

  # The retry offered when the page could not fetch a missing price: asks the
  # provider again at once, ignoring the remembered failure.
  def fetch
    metal = Zakat::Rules.validate_option!(:nisab_metal, params[:metal])
    date = Date.iso8601(params[:date].to_s)
    outcome = Zakat::MetalPriceFetcher.new(Current.family, metal: metal).fetch(date, force: true)
    details = { metal: helpers.zakat_metal_label(metal), date: helpers.format_date(date) }

    if outcome.priced?
      redirect_to zakat_path, notice: t(".fetched", **details)
    else
      redirect_to zakat_path, alert: t(".#{outcome.status}", **details)
    end
  rescue ArgumentError, Date::Error
    redirect_to zakat_path, alert: t(".invalid")
  end

  def destroy
    Current.family.zakat_metal_prices.find(params[:id]).destroy!

    redirect_to zakat_path, notice: t(".deleted")
  end

  private
    def price_params
      params.require(:zakat_metal_price).permit(:date, :metal, :price_per_gram, :currency)
    end
end
