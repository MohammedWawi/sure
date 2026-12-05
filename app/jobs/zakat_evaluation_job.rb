# Recalculates one person's Zakat: imports the prices and rates it needs,
# then stores the result (Zakat::Evaluator). Queued after every sync, when a
# Zakat setting changes and once a day. While one is waiting, more requests
# for the same person fold into it.
class ZakatEvaluationJob < ApplicationJob
  queue_as :medium_priority

  sidekiq_options lock: :until_executing,
                  lock_args_method: ->(args) { [ args.first.id ] },
                  on_conflict: :log

  def perform(user)
    return unless user.zakat_enabled?

    Zakat::Evaluator.new(user).evaluate!(import: true)
  end
end
