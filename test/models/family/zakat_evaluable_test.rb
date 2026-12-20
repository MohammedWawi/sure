require "test_helper"

class Family::ZakatEvaluableTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include ZakatTestHelper

  test "sharing, finance inclusion and removal refresh both sides, but changing permission alone does not" do
    owner, member = users(:josh, :ann)
    enable_zakat(owner)
    enable_zakat(member)
    account = zakat_account("Joint", owner: owner, balances: { Date.current => 1_000 })
    metal_prices("gold", Date.current => 10)
    prior = Zakat::Evaluator.new(owner).evaluate!
    clear_enqueued_jobs

    share = account.share_with!(member, include_in_finances: true)
    [ owner, member ].each { |payer| assert_enqueued_with(job: ZakatEvaluationJob, args: [ payer ]) }
    assert_equal :pending, owner.zakat_setting.reload.evaluation_state(prior)
    assert_equal 500, Zakat::Evaluator.new(owner.reload).evaluate!.wealth
    assert_no_enqueued_jobs(only: ZakatEvaluationJob) { share.update!(permission: "read_write") }
    assert_enqueued_jobs(2, only: ZakatEvaluationJob) { share.update!(include_in_finances: false) }
    assert_equal 1_000, Zakat::Evaluator.new(owner.reload).evaluate!.wealth
    assert_enqueued_jobs(2, only: ZakatEvaluationJob) { share.destroy! }
  end

  test "bulk sharing existing accounts refreshes the family once only when shares were added" do
    family = families(:empty)
    family.update!(default_account_sharing: "shared")
    enable_zakat(users(:josh))
    zakat_account("Cash", owner: users(:josh), balances: { Date.current => 1_000 })
    assert_enqueued_jobs(1, only: ZakatEvaluationJob) { family.auto_share_existing_accounts_with(users(:ann)) }
    assert_no_enqueued_jobs(only: ZakatEvaluationJob) { family.auto_share_existing_accounts_with(users(:ann)) }
  end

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
