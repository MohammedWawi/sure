# A person's Zakat results, read from their stored evaluation. The settings
# that produce them are on Settings > Zakat.
class ZakatController < ApplicationController
  def show
    @setting = Current.user.zakat_setting
    return redirect_to(settings_zakat_path, notice: t(".turn_on")) unless @setting&.enabled?

    @evaluation = Current.user.zakat_evaluation
    ZakatEvaluationJob.perform_later(Current.user) if @evaluation.nil?
  end
end
