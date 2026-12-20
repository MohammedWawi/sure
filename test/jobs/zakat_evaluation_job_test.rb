require "test_helper"

class ZakatEvaluationJobTest < ActiveJob::TestCase
  include ZakatTestHelper

  test "evaluates with fresh market data for someone who has Zakat on" do
    user = users(:josh)
    enable_zakat(user)
    Zakat::Evaluator.any_instance.expects(:evaluate!).with(import: true)

    ZakatEvaluationJob.perform_now(user)
  end

  test "a background refresh completes the hawl on the family's local date after midnight" do
    user = users(:josh)
    user.family.update!(timezone: "Asia/Hebron")
    enable_zakat(user)
    due = Date.new(2026, 1, 4)
    first = due - Zakat::LUNAR_YEAR_DAYS
    zakat_account("Cash", owner: user, balances: { first => 1_000 })
    metal_prices("gold", (first..due).step(7).index_with(10))
    MetalPrice.expects(:import_range).with(metal: "gold", start_date: first, end_date: due)

    Time.use_zone("UTC") do
      travel_to Time.utc(2026, 1, 3, 23, 30) do
        ZakatEvaluationJob.perform_now(user)
        result = user.reload.zakat_evaluation
        assert_equal due, result.as_of
        assert_equal due, result.completed_hawls.sole.ends_on
        assert_equal due, result.running_hawl.started_on
        refute result.outdated?
      end
    end
  end

  test "does nothing once Zakat is turned off" do
    user = users(:josh)
    Zakat::Evaluator.expects(:new).never

    ZakatEvaluationJob.perform_now(user)
  end

  test "a late failure does not mask a newer successful result" do
    user = users(:josh)
    enable_zakat(user)
    newer = lambda do
      Zakat::Evaluator.new(User.find(user.id)).evaluate!
      raise Timeout::Error
    end
    importer = Object.new
    importer.define_singleton_method(:import!, &newer)
    Zakat::MarketData.expects(:new).returns(importer)

    assert_raises(Timeout::Error) { ZakatEvaluationJob.perform_now(user) }
    assert_equal :ready, user.reload.zakat_setting.evaluation_state(user.zakat_evaluation)
  end
end
