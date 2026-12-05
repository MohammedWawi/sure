# The accounts that are a person's for Zakat, each with how it counts: the
# two boards on the Zakat settings page, and what Zakat::WealthSeries adds up.
#
# - Ownership (BR13, BR14): an account is theirs when they own it or it is
#   shared with them. Under the "finance_members" basis only shares that
#   count in their finances make them an owner; under "all_members" every
#   share does. A shared account is split equally among all its owners, the
#   same way for assets and liabilities.
# - Treatment (BR17–BR19): a counted asset adds `percent` of the person's
#   part to their wealth; a deducted liability takes its part away. Without
#   a choice, cash, investments and crypto count in full, property, vehicles
#   and other assets do not, card balances and other liabilities are
#   deducted, and loans are not (a long-term loan is not owed all at once).
class Zakat::AccountBoard
  Entry = Data.define(:account, :counted, :percent, :owners, :chosen) do
    def liability? = account.liability?
    def share = Rational(1, owners)
    def shared? = owners > 1

    # The part of the account's balance that counts, as a fraction.
    def weight
      return 0 unless counted

      factor = liability? ? -1 : (percent / 100)
      share * factor
    end
  end

  COUNTED_ASSETS = %w[Depository Investment Crypto].freeze
  DEDUCTED_LIABILITIES = %w[CreditCard OtherLiability].freeze

  attr_reader :user, :setting

  def initialize(user, setting: user.zakat_setting || user.build_zakat_setting)
    @user = user
    @setting = setting
  end

  def entries
    @entries ||= begin
      choices = user.zakat_account_choices.index_by(&:account_id)

      accounts.map do |account|
        choice = choices[account.id]
        Entry.new(
          account: account,
          counted: choice ? choice.counted : default_counted?(account),
          percent: choice ? choice.percent.to_d : BigDecimal("100"),
          owners: owners_of(account),
          chosen: choice.present?
        )
      end
    end
  end

  def counted
    entries.select(&:counted)
  end

  def assets
    entries.reject(&:liability?)
  end

  def liabilities
    entries.select(&:liability?)
  end

  def default_counted?(account)
    list = account.liability? ? DEDUCTED_LIABILITIES : COUNTED_ASSETS
    list.include?(account.accountable_type)
  end

  private
    def accounts
      scope = setting.ownership_basis == "all_members" ? Account.accessible_by(user) : Account.included_in_finances_for(user)
      Account.where(id: scope.where(family_id: user.family_id).select(:id))
        .visible.includes(:accountable, :account_shares).order(:name)
    end

    def owners_of(account)
      shares = account.account_shares.reject { |share| share.user_id == account.owner_id }
      shares = shares.select(&:include_in_finances) if setting.ownership_basis == "finance_members"
      1 + shares.size
    end
end
