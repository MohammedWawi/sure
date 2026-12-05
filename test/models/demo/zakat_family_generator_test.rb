require "test_helper"

class Demo::ZakatFamilyGeneratorTest < ActiveSupport::TestCase
  setup do
    Security.stubs(:provider).returns(nil)
    ExchangeRate.stubs(:provider).returns(nil)
    @today = Date.new(2026, 12, 5)
  end

  test "builds a family whose Zakat page has something to show for every rule" do
    family = Demo::ZakatFamilyGenerator.new(email: "zakat-demo-test@example.com", today: @today).generate!
    user = family.users.sole

    assert user.zakat_enabled?
    assert user.preview_features_enabled?
    assert_equal 8, family.accounts.count
    assert user.admin?, "an admin can change the family's Zakat settings"
    assert family.accounts.all? { |account| account.owned_by?(user) }, "the owner can change how each account counts"

    result = Zakat::Assessment.new(family, as_of: @today).result

    assert_equal :hawl_incomplete, result.status
    assert_equal @today + Demo::ZakatFamilyGenerator::DAYS_TO_DUE_DATE, result.due_date
    assert result.amount_if_due.positive?
    assert_empty result.warnings

    by_label = result.lines.group_by(&:label)
    assert by_label["Euro Savings"].sole.amount.positive?, "the EUR account converts at the written rates"
    assert_equal %i[cash_part holdings_part], by_label["Brokerage"].map(&:note).sort
    assert_equal :twelve_months_of_payments, by_label["Home Mortgage"].sole.note
    assert_equal :retirement, by_label["401(k)"].sole.rule_key
    assert by_label["Rewards Credit Card"].sole.deduction?
    assert_nil by_label["Family Home"]
    month_ends = (result.year_start..@today).count { |date| date == date.end_of_month }
    assert_equal month_ends, result.months.size
    assert_operator result.months.size, :>=, 10
  end

  test "the rake task prints how to sign in" do
    require "rake"
    RakeTaskTestHelper.load_task("zakat:demo", "zakat")
    RakeTaskTestHelper.prepare("zakat:demo")

    output = nil
    ENV["ZAKAT_DEMO_EMAIL"] = "zakat-rake-test@example.com"
    begin
      output, = capture_io { Rake::Task["zakat:demo"].invoke }
    ensure
      ENV.delete("ZAKAT_DEMO_EMAIL")
    end

    assert_match(/8 accounts/, output)
    assert User.exists?(email: "zakat-rake-test@example.com")
  end
end
