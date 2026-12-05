class ZakatAccountSettingsController < ApplicationController
  include AccountAuthorizable

  before_action :require_preview_features!

  # How an account counts is an edit of the account, so it follows the
  # account's own permissions: its owner and full-control members.
  def update
    account = Current.family.accounts.find(params[:account_id])
    return unless require_account_permission!(account, :write, redirect_path: zakat_path(anchor: "zakat-accounts"))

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
