class ZakatProfilesController < ApplicationController
  before_action :require_preview_features!
  # The profile is the whole family's: its anniversary and rules change every
  # member's figure, so only an admin edits it.
  before_action :require_admin!

  def update
    profile = Current.family.zakat_profile || Current.family.build_zakat_profile

    if profile.update(profile_params)
      redirect_to zakat_path, notice: t(".saved")
    else
      redirect_to zakat_path, alert: profile.errors.full_messages.to_sentence
    end
  end

  private
    def profile_params
      params.require(:zakat_profile).permit(:anniversary_date, :jewelry_rule, :debt_rule)
    end
end
