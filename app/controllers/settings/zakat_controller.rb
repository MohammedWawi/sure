# A person's Zakat settings: the calculation choices and which of their
# accounts count. Every member has their own (BR2); results are on the Zakat
# page (ZakatController).
class Settings::ZakatController < ApplicationController
  layout "settings"

  def rules
  end

  def show
    @setting = Current.user.zakat_setting!
    @board = Zakat::AccountBoard.new(Current.user, setting: @setting)
  end

  def update
    @setting = Current.user.zakat_setting!

    if @setting.update(setting_params)
      anchor = "zakat-hawl-start" if setting_params.key?(:hawl_start_mode)
      redirect_to settings_zakat_path(anchor: anchor), notice: t(".saved")
    else
      @board = Zakat::AccountBoard.new(Current.user, setting: @setting)
      render :show, status: :unprocessable_entity
    end
  end

  private
    def setting_params
      params.require(:zakat_setting).permit(:enabled, :nisab_metal, :year_type, :hawl_method, :zakat_base,
                                           :ownership_basis, :currency, :hawl_start_mode, :hawl_start_on)
    end
end
