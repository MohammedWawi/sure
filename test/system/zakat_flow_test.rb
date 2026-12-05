require "application_system_test_case"

# The hackathon's end-to-end check, in a real browser: turn Zakat on, set up
# the family, enter a gold price, see the amount, add a backdated deposit,
# sync, and see the amount follow the new entry.
class ZakatFlowTest < ApplicationSystemTestCase
  include ActiveJob::TestHelper

  setup do
    Security.stubs(:provider).returns(nil)
    ExchangeRate.stubs(:provider).returns(nil)

    @user = users(:empty)
    @family = @user.family
    @family.update!(auto_sync_on_login: false)
    @user.update!(preferences: (@user.preferences || {}).merge("preview_features_enabled" => true, "zakat_enabled" => true))

    @anniversary = Date.current - 300
    @checking = @family.accounts.create!(name: "Checking", accountable: Depository.new, balance: 0, currency: "USD")
    @checking.entries.create!(
      entryable: Valuation.new(kind: "opening_anchor"),
      amount: 12_000,
      name: Valuation.build_opening_anchor_name("Depository"),
      currency: "USD",
      date: @anniversary - 100
    )
    Balance::Materializer.new(@checking, strategy: :forward).materialize_balances
  end

  test "the estimate appears after setup and follows a backdated deposit" do
    sign_in @user
    visit zakat_path
    assert_text I18n.t("zakat.summary.not_set_up.title")

    within "#zakat-profile" do
      fill_in I18n.t("zakat.profile_form.anniversary_date"), with: @anniversary
      click_on I18n.t("zakat.profile_form.save")
    end
    assert_text I18n.t("zakat.summary.missing_price.title", metal: "gold")

    within "#zakat-prices" do
      fill_in I18n.t("zakat.prices.date"), with: @anniversary
      fill_in I18n.t("zakat.prices.price_per_gram"), with: "100"
      click_on I18n.t("zakat.prices.add")
    end

    # 12,000 × 2.5%, projected because the year has 54 days left.
    within "#zakat-summary" do
      assert_text I18n.t("zakat.summary.hawl_incomplete.label")
      assert_text "$300.00"
    end

    add_deposit(4_000, on: Date.current - 100)
    sync_family

    visit zakat_path
    within "#zakat-summary" do
      assert_text "$400.00"
    end
    within "#zakat-calculation" do
      assert_text "$16,000.00"
    end
  end

  private
    def add_deposit(amount, on:)
      visit new_transaction_path(nature: "inflow", account_id: @checking.id)
      fill_in "Date", with: on
      find("input[name='entry[amount]']").set(amount)
      # The name combobox copies free text into the field the form sends only
      # after its debounced search runs; leaving it sooner clears the text.
      fill_in "entry_name", with: "Backdated deposit"
      wait_until(timeout: 5) { evaluate_script("document.getElementById('entry_name-hw-hidden-field').value") == "Backdated deposit" }
      click_on I18n.t("transactions.form.submit")

      wait_until { @checking.entries.where(name: "Backdated deposit").exists? }
      entry = @checking.entries.find_by!(name: "Backdated deposit")
      assert_equal [ on, amount ], [ entry.date, -entry.amount.to_i ]
    end

    # The sync button on the accounts page queues the family sync; the test
    # adapter runs the queued jobs here, as Sidekiq would.
    def sync_family
      visit accounts_path
      find("[aria-label='#{I18n.t("accounts.index.sync")}']").click
      assert_text I18n.t("accounts.sync_all.syncing")
      perform_enqueued_jobs
      wait_until { @checking.reload.balance == 16_000 }
      assert_equal 16_000, @checking.balance
    end
end
