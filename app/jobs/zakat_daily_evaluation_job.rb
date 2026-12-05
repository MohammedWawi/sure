# Once a day, recalculates the Zakat of everyone who has it on, so a hawl
# completes on its date and nisab follows the day's price even when nothing
# was synced (BR1, BR8, BR9).
class ZakatDailyEvaluationJob < ApplicationJob
  queue_as :scheduled

  def perform
    User.joins(:zakat_setting).where(zakat_settings: { enabled: true }).find_each do |user|
      ZakatEvaluationJob.perform_later(user)
    end
  end
end
