# Recalculates the Zakat of every member who has it on, after a sync and once
# a day (BR1, BR9). Each member's evaluation runs as its own job.
module Family::ZakatEvaluable
  extend ActiveSupport::Concern

  def zakat_payers
    users.joins(:zakat_setting).where(zakat_settings: { enabled: true })
  end

  def evaluate_zakat_later
    zakat_payers.find_each { |user| ZakatEvaluationJob.perform_later(user) }
  end
end
