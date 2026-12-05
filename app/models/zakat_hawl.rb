# One hawl of a stored evaluation, as Zakat::HawlTracker found it.
class ZakatHawl < ApplicationRecord
  include Monetizable

  STATUSES = %w[running completed broken].freeze

  belongs_to :zakat_evaluation

  validates :status, inclusion: { in: STATUSES }

  monetize :start_wealth, :start_nisab, :stop_wealth, :stop_nisab, :minimum_wealth, :latest_wealth, :base, :zakat_amount

  delegate :currency, to: :zakat_evaluation

  def running? = status == "running"
  def completed? = status == "completed"
  def broken? = status == "broken"

  def days_left(as_of = zakat_evaluation.as_of)
    [ (ends_on - as_of).to_i, 0 ].max
  end
end
