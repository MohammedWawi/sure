# The stored result of a person's latest Zakat evaluation (Zakat::Evaluator),
# refreshed after every sync and once a day. Pages and reports read it
# instead of walking the person's history on every request.
#
# Each result can be traced to its history (BR12): the hawls with their
# start, interruption and completion dates and the wealth and nisab on each,
# the settings used, every account's part on the last day, and what data was
# missing (`disclosures`, BR22).
class ZakatEvaluation < ApplicationRecord
  include Monetizable

  # no_accounts: nothing counts for Zakat yet.
  # missing_data: wealth or nisab is unknown on the last day.
  # below_nisab: no hawl is running.
  # hawl_running: a hawl is running; Zakat is due when it completes.
  STATUSES = %w[no_accounts missing_data below_nisab hawl_running].freeze

  belongs_to :user
  has_many :hawls, -> { order(:position) }, class_name: "ZakatHawl", dependent: :delete_all, inverse_of: :zakat_evaluation

  validates :status, inclusion: { in: STATUSES }
  validates :as_of, :currency, :evaluated_at, presence: true

  monetize :wealth, :nisab, :price_per_gram

  def running_hawl
    hawls.find(&:running?)
  end

  def completed_hawls
    hawls.select(&:completed?)
  end

  # Completed hawls whose due date falls in `period`.
  def completed_in(period)
    completed_hawls.select { |hawl| period.cover?(hawl.ends_on) }
  end

  def setting(key)
    settings[key.to_s]
  end
end
