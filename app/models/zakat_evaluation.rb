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

  # Lock the member, since there may be no evaluation row yet. Jobs can
  # overlap during imports. evaluated_at records when each one began.
  def self.replace_for!(user, attributes:, hawls:)
    user.with_lock do
      result = user.zakat_evaluation || user.build_zakat_evaluation
      if result.persisted? && (result.as_of > attributes.fetch(:as_of) || result.evaluated_at > attributes.fetch(:evaluated_at))
        next result
      end

      result.update!(attributes)
      result.hawls.delete_all
      rows = hawls.each_with_index.map do |hawl, position|
        hawl.to_h.merge(zakat_evaluation_id: result.id, position: position)
      end
      ZakatHawl.insert_all!(rows) if rows.any?
      result.hawls.reset
      result
    end
  end

  def outdated?
    # The saved quote is a calculation input, independent of member preferences.
    as_of < user.family.local_date || settings.except("metal_price_on") != user.zakat_setting&.snapshot ||
      user.zakat_account_choices.where("updated_at > ?", evaluated_at).exists?
  end

  def running_hawl
    hawls.find(&:running?)
  end

  def running_below_nisab?
    running_hawl.present? && wealth.present? && nisab.present? && wealth < nisab
  end

  def current_estimate_money
    # Older saved results can still contain a projection during a dip.
    running_below_nisab? ? Money.new(0, currency) : running_hawl&.zakat_amount_money
  end

  # A hypothetical finish at the saved threshold never changes the actual estimate.
  def estimate_at_nisab_money
    return unless setting(:hawl_method) == "start_end" && wealth && nisab && wealth < nisab
    return unless setting(:rate).present?

    base = uses_running_minimum? ? running_hawl.minimum_wealth : nisab
    Money.new((base * setting(:rate).to_d).round(4), currency)
  end

  def uses_running_minimum?
    setting(:zakat_base) == "minimum" && running_hawl.present?
  end

  def metal_price_on
    Date.iso8601(setting(:metal_price_on)) if setting(:metal_price_on).present?
  end

  def partial_history?
    wealth.present? && disclosures.any? { |gap| gap["kind"] == "history_starts_later" }
  end

  def hawl_start_on
    Date.iso8601(setting(:hawl_start_on)) if setting(:hawl_start_on).present?
  end

  # Use the first hawl, even if it later broke or completed. A later
  # running hawl does not mean that the original start was ineligible.
  def hawl_start_issue
    return if hawl_start_on.nil? || status == "no_accounts" || hawls.first&.started_on == hawl_start_on
    return :missing_data if disclosures.any? { |gap| gap["kind"] == "missing_start_history" }

    :below_nisab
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

  # The balance column shows whole accounts in their own currencies, before
  # ownership shares, exclusions and Zakat percentages. Debts reduce the net.
  def net_balances_by_currency
    lines.each_with_object(Hash.new(0)) do |line, totals|
      next if line["balance"].blank?

      balance = line["balance"].to_d
      totals[line.fetch("currency")] += line["liability"] ? -balance : balance
    end
  end
end
