require "test_helper"

class Family::ZakatEvaluableTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "queues an evaluation only for members who have Zakat on" do
    family = families(:empty)
    users(:josh).create_zakat_setting!(enabled: true)
    users(:ann).create_zakat_setting!(enabled: false)
    clear_enqueued_jobs

    family.evaluate_zakat_later

    assert_enqueued_jobs 1, only: ZakatEvaluationJob
    assert_enqueued_with(job: ZakatEvaluationJob, args: [ users(:josh) ])
  end
end
