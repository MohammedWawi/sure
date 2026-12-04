class ZakatAccountSettingsController < ApplicationController
  before_action :require_preview_features!

  def update
    account = Current.family.accounts.find(params[:account_id])
    setting = account.zakat_account_setting || account.build_zakat_account_setting

    if setting.update(setting_params)
      redirect_to zakat_path(anchor: "zakat-accounts"), notice: t(".saved", account: account.name)
    else
      redirect_to zakat_path(anchor: "zakat-accounts"), alert: setting.errors.full_messages.to_sentence
    end
  end

  private
    # A blank percentage means "use the default" (100%).
    def setting_params
      permitted = params.require(:zakat_account_setting).permit(:treatment, :zakatable_percent)
      permitted[:zakatable_percent] = nil if permitted[:zakatable_percent].blank?
      permitted
    end
end
