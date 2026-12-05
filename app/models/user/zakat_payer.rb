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

  def zakat_setting!
    zakat_setting || build_zakat_setting
  end
end
