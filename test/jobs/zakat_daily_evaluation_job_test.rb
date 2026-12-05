require "test_helper"

class ZakatDailyEvaluationJobTest < ActiveJob::TestCase
  include ZakatTestHelper

  test "queues an evaluation for each person who has Zakat on, so hawls complete without a sync" do
    josh = users(:josh)
    ann = users(:ann)
    enable_zakat(josh)
    ann.create_zakat_setting!(enabled: false)
    clear_enqueued_jobs

    ZakatDailyEvaluationJob.perform_now

    assert_enqueued_jobs 1, only: ZakatEvaluationJob
    assert_enqueued_with(job: ZakatEvaluationJob, args: [ josh ])
  end

  test "is scheduled once a day" do
    schedule = YAML.load_file(Rails.root.join("config/schedule.yml"))

    assert_equal "ZakatDailyEvaluationJob", schedule.dig("evaluate_zakat_daily", "class")
  end
end
