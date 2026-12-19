require "test_helper"

class ZakatEvaluationJobTest < ActiveJob::TestCase
  include ZakatTestHelper

  test "evaluates with fresh market data for someone who has Zakat on" do
    user = users(:josh)
    enable_zakat(user)
    Zakat::Evaluator.any_instance.expects(:evaluate!).with(import: true)

    ZakatEvaluationJob.perform_now(user)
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
