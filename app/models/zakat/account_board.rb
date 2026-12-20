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
  Entry = Data.define(:account, :counted, :percent, :owners, :chosen, :disabled_on) do
    def liability? = account.liability?
    def share = Rational(1, owners)
    def shared? = owners > 1
    def active_on?(date) = disabled_on.nil? || date < disabled_on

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

  # Settings list current accounts. The daily history also needs balances
  # before a disabled account's net-worth cutoff.
  def entries
    historical_entries.reject(&:disabled_on)
  end

  def historical_entries
    @historical_entries ||= begin
      choices = user.zakat_account_choices.index_by(&:account_id)

      accounts.map do |account|
        choice = choices[account.id]
        Entry.new(
          account: account,
          counted: choice ? choice.counted : default_counted?(account),
          percent: choice ? choice.percent.to_d : BigDecimal("100"),
          owners: owners_of(account),
          chosen: choice.present?,
          disabled_on: disabled_on(account)
        )
      end
    end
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
        .historical.includes(:accountable, :account_shares).order(:name)
    end

    def disabled_on(account)
      return unless account.disabled?

      (account.disabled_at || account.updated_at).in_time_zone(user.family.resolved_time_zone).to_date
    end

    def owners_of(account)
      shares = account.account_shares.reject { |share| share.user_id == account.owner_id }
      shares = shares.select(&:include_in_finances) if setting.ownership_basis == "finance_members"
      1 + shares.size
    end
end
