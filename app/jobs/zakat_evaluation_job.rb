# Recalculates one person's Zakat: imports the prices and rates it needs,
# then stores the result (Zakat::Evaluator). Queued after successful syncs, when a
# Zakat setting changes and once a day. While one is waiting, more requests
# for the same person fold into it.
class ZakatEvaluationJob < ApplicationJob
  queue_as :medium_priority

  sidekiq_options lock: :until_executing,
                  lock_args_method: ->(args) { [ args.first.id ] },
                  on_conflict: :log

  before_enqueue do
    ZakatSetting.where(user_id: arguments.first.id, enabled: true).update_all(evaluation_requested_at: Time.current)
  end

  def perform(user)
    return unless user.zakat_enabled?

    started_at = Time.current
    Zakat::Evaluator.new(user).evaluate!(import: true)
  rescue StandardError
    if started_at
      ZakatSetting.where(user_id: user.id, enabled: true)
        .where("evaluation_failed_at IS NULL OR evaluation_failed_at < ?", started_at)
        .update_all(evaluation_failed_at: started_at)
    end
    raise
  end
end
