require "test_helper"

# Zakat is worked out from the family's live records, not a stored snapshot:
# adding, editing, deleting and importing entries, even backdated ones, all
# change the result once the balances are rebuilt, as a sync does.
class Zakat::LiveDataTest < ActiveSupport::TestCase
  include EntriesTestHelper

  TODAY = Date.new(2026, 12, 4)

  setup do
    travel_to TODAY.noon

    @family = families(:empty)
    @family.create_zakat_profile!(anniversary_date: Date.new(2026, 1, 1))
    @family.zakat_metal_prices.create!(date: Date.new(2025, 1, 1), metal: "gold", price_per_gram: 100, currency: "USD")
    @checking = @family.accounts.create!(name: "Checking", accountable: Depository.new, balance: 0, currency: "USD")
    create_valuation(account: @checking, kind: "opening_anchor", date: Date.new(2025, 12, 1), amount: 20_000)
    rebuild_balances
  end

  test "a backdated transaction changes the result" do
    before = assess

    create_transaction(account: @checking, date: TODAY - 3.months, amount: 2_000, name: "Backdated expense")
    rebuild_balances
    after = assess

    assert_equal usd(20_000), before.net
    assert_equal usd(18_000), after.net
    assert_equal [ usd(500), usd(450) ], [ before.amount_if_due, after.amount_if_due ]
  end

  test "a backdated transaction that dips below nisab restarts the hawl" do
    create_transaction(account: @checking, date: TODAY - 3.months, amount: 15_000, name: "Large expense")
    create_transaction(account: @checking, date: TODAY - 3.months + 1, amount: -15_000, name: "Refund")
    rebuild_balances

    result = assess

    assert_equal TODAY - 3.months + 1, result.hawl.start_date
    assert_includes result.warnings.map(&:kind), :hawl_started_after_anniversary
  end

  test "editing an entry changes the result" do
    entry = create_transaction(account: @checking, date: TODAY - 2.months, amount: 2_000)
    rebuild_balances
    before = assess

    entry.update!(amount: 4_000)
    rebuild_balances

    assert_equal [ usd(18_000), usd(16_000) ], [ before.net, assess.net ]
  end

  test "deleting an entry changes the result" do
    entry = create_transaction(account: @checking, date: TODAY - 2.months, amount: 2_000)
    rebuild_balances
    before = assess

    entry.destroy!
    rebuild_balances

    assert_equal [ usd(18_000), usd(20_000) ], [ before.net, assess.net ]
  end

  test "an import changes the result" do
    before = assess
    import = @family.imports.create!(
      type: "TransactionImport",
      account: @checking,
      raw_file_str: "date,name,amount\n#{(TODAY - 4.months).iso8601},Imported rent,-3000\n#{(TODAY - 1.month).iso8601},Imported bonus,500\n",
      date_col_label: "date",
      date_format: "%Y-%m-%d",
      name_col_label: "name",
      amount_col_label: "amount",
      amount_type_strategy: "signed_amount",
      signage_convention: "inflows_positive"
    )
    import.generate_rows_from_csv
    import.reload.publish
    rebuild_balances

    assert_equal "complete", import.reload.status
    assert_equal [ usd(20_000), usd(17_500) ], [ before.net, assess.net ]
  end

  test "the cached result is replaced when a sync completes" do
    with_memory_cache do
      before = @family.zakat_assessment(as_of: TODAY, user: nil)
      create_transaction(account: @checking, date: TODAY - 3.months, amount: 2_000)
      rebuild_balances

      assert_equal before.net, @family.reload.zakat_assessment(as_of: TODAY, user: nil).net

      @family.touch(:latest_sync_completed_at)

      assert_equal usd(18_000), @family.reload.zakat_assessment(as_of: TODAY, user: nil).net
    end
  end

  private
    def assess
      Zakat::Assessment.new(@family.reload, as_of: TODAY).result
    end

    def rebuild_balances
      Balance::Materializer.new(@checking.reload, strategy: :forward).materialize_balances
    end

    def with_memory_cache
      original = Rails.cache
      Rails.cache = ActiveSupport::Cache::MemoryStore.new
      yield
    ensure
      Rails.cache = original
    end

    def usd(amount)
      Money.new(amount, "USD")
    end
end
