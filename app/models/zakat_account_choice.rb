# A person's choice for one account (BR17–BR19): whether an asset counts for
# their Zakat, or a liability is deducted, and for a counted asset how much of
# it counts. Without a row, Zakat::AccountBoard decides from the account type.
class ZakatAccountChoice < ApplicationRecord
  belongs_to :user
  belongs_to :account

  validates :counted, inclusion: { in: [ true, false ] }
  validates :percent, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }
  validates :account_id, uniqueness: { scope: :user_id }
  validate :account_in_users_family

  after_commit :evaluate_later

  private
    def account_in_users_family
      return if account.nil? || user.nil?

      errors.add(:account, :invalid) unless account.family_id == user.family_id
    end

    def evaluate_later
      ZakatEvaluationJob.perform_later(user) if user&.zakat_enabled?
    end
end
