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
end
