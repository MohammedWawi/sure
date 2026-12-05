# Moves one of the person's accounts between the Zakat boards (counted or
# not, deducted or not) and sets how much of a counted asset counts. Only an
# account on their own board can be changed.
class Settings::ZakatAccountsController < ApplicationController
  def update
    board = Zakat::AccountBoard.new(Current.user, setting: Current.user.zakat_setting!)
    entry = board.entries.find { |item| item.account.id == params[:id] }
    return head :not_found if entry.nil?

    choice = Current.user.zakat_account_choices.find_or_initialize_by(account: entry.account)
    choice.counted = entry.counted if choice.new_record?
    choice.percent = entry.percent if choice.new_record?
    choice.assign_attributes(choice_params)

    if choice.save
      redirect_to settings_zakat_path(anchor: "zakat-accounts"), notice: t(".saved", account: entry.account.name)
    else
      redirect_to settings_zakat_path(anchor: "zakat-accounts"), alert: choice.errors.full_messages.to_sentence
    end
  end

  private
    def choice_params
      params.require(:zakat_account_choice).permit(:counted, :percent)
    end
end
