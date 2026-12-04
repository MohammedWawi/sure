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

  def destroy
    Current.family.zakat_metal_prices.find(params[:id]).destroy!

    redirect_to zakat_path, notice: t(".deleted")
  end

  private
    def price_params
      params.require(:zakat_metal_price).permit(:date, :metal, :price_per_gram, :currency)
    end
end
