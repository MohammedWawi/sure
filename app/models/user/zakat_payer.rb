# A family member's own Zakat: their choices, their account choices and the
# stored result of their latest evaluation (BR2).
module User::ZakatPayer
  extend ActiveSupport::Concern

  included do
    has_one :zakat_setting, dependent: :destroy
    has_many :zakat_account_choices, dependent: :destroy
    has_one :zakat_evaluation, dependent: :destroy
  end

  def zakat_enabled?
    zakat_setting&.enabled? || false
  end

  # Removing individual lines would still expose the account in totals,
  # past hawls and disclosures. Withhold the whole result until refreshed.
  def visible_zakat_evaluation
    result = zakat_evaluation
    return unless result

    ids = result.lines.pluck("account_id") | result.disclosures.pluck("account_id").compact |
      Array(result.setting(:historical_account_ids))
    return result if ids.empty?

    allowed = family.accounts.historical.accessible_by(self).where(id: ids).pluck(:id)
    result if (ids - allowed).empty?
  end

  def zakat_setting!
    zakat_setting || build_zakat_setting
  end
end
