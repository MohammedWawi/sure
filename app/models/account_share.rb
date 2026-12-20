class AccountShare < ApplicationRecord
  belongs_to :account
  belongs_to :user

  PERMISSIONS = %w[full_control read_write read_only].freeze
  # Share tiers that may annotate (category, tags, notes, merchant); owners
  # always can. Single source for the per-account check and bulk scopes.
  ANNOTATE_PERMISSIONS = %w[full_control read_write].freeze
  # Fields those annotate-only tiers may change: notes on the entry, and
  # category, merchant and tags on its transaction. Single-entry edits and
  # bulk edits both filter through these lists.
  ANNOTATE_ENTRY_ATTRIBUTES = %i[notes].freeze
  ANNOTATE_TRANSACTION_ATTRIBUTES = %i[category_id merchant_id tag_ids].freeze

  validates :permission, inclusion: { in: PERMISSIONS }
  validates :user_id, uniqueness: { scope: :account_id }
  validate :cannot_share_with_owner
  validate :user_in_same_family

  # A change in the denominator affects the other holders too. Account
  # deletion already refreshes the family through its post-sync hook.
  after_commit :refresh_zakat, if: -> { destroyed? || previously_new_record? || saved_change_to_include_in_finances? }

  # Default sharing uses insert_all, which skips model callbacks.
  def self.insert_default_shares(records, family:)
    return if records.empty?

    inserted = insert_all(records, unique_by: %i[account_id user_id], returning: %w[id])
    ActiveRecord.after_all_transactions_commit { family.evaluate_zakat_later } if inserted.any?
    inserted
  end

  scope :with_permission, ->(permission) { where(permission: permission) }

  def full_control?
    permission == "full_control"
  end

  def read_write?
    permission == "read_write"
  end

  def read_only?
    permission == "read_only"
  end

  def can_annotate?
    permission.in?(ANNOTATE_PERMISSIONS)
  end

  def can_edit?
    full_control?
  end

  private

    def refresh_zakat
      return if destroyed_by_association&.active_record == Account

      account&.family&.evaluate_zakat_later
    end

    def cannot_share_with_owner
      if account && user && account.owner_id == user_id
        errors.add(:user, "is already the owner of this account")
      end
    end

    def user_in_same_family
      if account && user && user.family_id != account.family_id
        errors.add(:user, "must be in the same family")
      end
    end
end
