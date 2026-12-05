# Recalculates the person's Zakat now, rather than waiting for the next sync
# or the daily run.
class Zakat::EvaluationsController < ApplicationController
  def create
    ZakatEvaluationJob.perform_later(Current.user) if Current.user.zakat_enabled?
    redirect_to zakat_path, notice: t(".queued")
  end
end
