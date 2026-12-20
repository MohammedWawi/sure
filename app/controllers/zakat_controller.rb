# A person's Zakat results, read from their stored evaluation. The settings
# that produce them are on Settings > Zakat.
class ZakatController < ApplicationController
  def show
    @setting = Current.user.zakat_setting
    return redirect_to(settings_zakat_path, notice: t(".turn_on")) unless @setting&.enabled?

    @evaluation = Current.user.visible_zakat_evaluation
    @evaluation_state = @setting.evaluation_state(@evaluation)
    if @evaluation_state == :empty && !turbo_frame_request?
      ZakatEvaluationJob.perform_later(Current.user)
      @evaluation_state = :pending
    end
  end
end
