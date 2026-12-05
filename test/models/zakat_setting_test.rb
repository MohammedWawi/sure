require "test_helper"

class ZakatSettingTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user = users(:josh)
  end

  test "defaults to the gold nisab, a lunar year, continuity and the end-of-hawl value" do
    setting = @user.zakat_setting!

    assert_equal %w[gold lunar continuous end_value finance_members],
                 [ setting.nisab_metal, setting.year_type, setting.hawl_method, setting.zakat_base, setting.ownership_basis ]
    assert_equal BigDecimal("0.025"), setting.rate
    assert_equal 85, setting.nisab_grams
  end

  test "a solar year uses 2.577% and silver 595 g" do
    setting = ZakatSetting.new(user: @user, year_type: "solar", nisab_metal: "silver")

    assert_equal BigDecimal("0.02577"), setting.rate
    assert_equal 595, setting.nisab_grams
  end

  test "uses the family currency until the person picks another" do
    setting = @user.zakat_setting!
    assert_equal @user.family.primary_currency_code, setting.calculation_currency

    setting.currency = "eur"
    assert_equal "EUR", setting.calculation_currency
  end

  test "rejects unknown choices and currencies" do
    setting = ZakatSetting.new(user: @user, nisab_metal: "platinum", year_type: "weekly", currency: "XXQ")

    assert_not setting.valid?
    assert_includes setting.errors.attribute_names, :nisab_metal
    assert_includes setting.errors.attribute_names, :year_type
    assert_includes setting.errors.attribute_names, :currency
  end

  test "changing a setting recalculates, but only while Zakat is on" do
    assert_no_enqueued_jobs(only: ZakatEvaluationJob) { @user.create_zakat_setting!(enabled: false) }

    assert_enqueued_with(job: ZakatEvaluationJob, args: [ @user ]) do
      @user.zakat_setting.update!(enabled: true)
    end
  end
end
