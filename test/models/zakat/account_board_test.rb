require "test_helper"

class Zakat::AccountBoardTest < ActiveSupport::TestCase
  include ZakatTestHelper

  setup do
    @josh = users(:josh)
    @ann = users(:ann)
    @day = Date.new(2026, 1, 1)
  end

  test "cash counts in full, a home does not, a card is deducted and a loan is not, by default" do
    zakat_account("Checking", owner: @josh, balances: { @day => 100 })
    zakat_account("Home", owner: @josh, balances: { @day => 300_000 }, type: Property)
    zakat_account("Card", owner: @josh, balances: { @day => 50 }, type: CreditCard)
    zakat_account("Mortgage", owner: @josh, balances: { @day => 200_000 }, type: Loan)

    counted = board(@josh).entries.to_h { |entry| [ entry.account.name, entry.counted ] }

    assert_equal({ "Card" => true, "Checking" => true, "Home" => false, "Mortgage" => false }, counted)
  end

  test "a choice overrides the default and sets how much of an asset counts" do
    home = zakat_account("Home", owner: @josh, balances: { @day => 300_000 }, type: Property)
    @josh.zakat_account_choices.create!(account: home, counted: true, percent: 40)

    entry = board(@josh).entries.sole

    assert entry.counted
    assert_equal BigDecimal("0.4"), entry.weight
  end

  test "a shared account is split equally between its owner and the members who count it in their finances" do
    joint = zakat_account("Joint", owner: @josh, balances: { @day => 1_000 })
    joint.share_with!(@ann, permission: "full_control", include_in_finances: true)

    assert_equal Rational(1, 2), board(@josh).entries.sole.weight
    assert_equal Rational(1, 2), board(@ann).entries.sole.weight
  end

  test "a share left out of finances makes no owner under the finance basis, but does under the all-members basis" do
    joint = zakat_account("Joint", owner: @josh, balances: { @day => 1_000 })
    joint.share_with!(@ann, permission: "read_only", include_in_finances: false)

    assert_equal 1, board(@josh).entries.sole.owners
    assert_empty board(@ann).entries

    all_members = ZakatSetting.new(user: @ann, ownership_basis: "all_members")
    assert_equal Rational(1, 2), Zakat::AccountBoard.new(@ann, setting: all_members).entries.sole.weight
  end

  test "a shared liability is split the same way" do
    card = zakat_account("Joint card", owner: @josh, balances: { @day => 300 }, type: CreditCard)
    card.share_with!(@ann, permission: "full_control", include_in_finances: true)

    assert_equal Rational(-1, 2), board(@ann).entries.sole.weight
  end

  test "accounts of another family never appear" do
    zakat_account("Mine", owner: @josh, balances: { @day => 1 })

    assert_equal [ "Mine" ], board(@josh).entries.map { |entry| entry.account.name }
    assert_empty board(users(:family_admin)).entries.select { |entry| entry.account.family_id == zakat_family.id }
  end

  private
    def board(user)
      Zakat::AccountBoard.new(user, setting: user.zakat_setting!)
    end
end
