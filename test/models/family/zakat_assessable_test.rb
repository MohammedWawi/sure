require "test_helper"

class Family::ZakatAssessableTest < ActiveSupport::TestCase
  include ProviderTestHelper

  TODAY = Date.new(2026, 12, 4)

  setup do
    @family = families(:empty)
    @admin = users(:empty)
    @member = users(:new_email)
    @family.create_zakat_profile!(anniversary_date: Date.new(2026, 1, 1))
    @family.zakat_metal_prices.create!(date: Date.new(2025, 1, 1), metal: "gold", price_per_gram: 100, currency: "USD")

    @own = create_account("Admin's checking", owner: @admin, amount: 20_000)
    @private = create_account("Member's private savings", owner: @member, amount: 5_000)
  end

  test "a viewer's assessment covers the accounts they may see" do
    admin_view = @family.zakat_assessment(as_of: TODAY, user: @admin)
    member_view = @family.zakat_assessment(as_of: TODAY, user: @member)
    whole_family = @family.zakat_assessment(as_of: TODAY, user: nil)

    assert_equal [ "Admin's checking" ], admin_view.accounts.map(&:account_name)
    assert_equal [ "Member's private savings" ], member_view.accounts.map(&:account_name)
    assert_equal [ "Admin's checking", "Member's private savings" ], whole_family.accounts.map(&:account_name)
    assert_equal [ usd(20_000), usd(5_000), usd(25_000) ], [ admin_view.net, member_view.net, whole_family.net ]
  end

  test "sharing an account brings it into the other member's figure, cached result included" do
    with_memory_cache do
      assert_equal usd(5_000), @family.zakat_assessment(as_of: TODAY, user: @member).net

      @own.share_with!(@member, permission: "read_only")

      assert_equal usd(25_000), @family.reload.zakat_assessment(as_of: TODAY, user: @member).net
    end
  end

  test "a missing price is fetched only when asked, and the fresh result is returned" do
    @family.zakat_metal_prices.destroy_all
    provider = mock
    ExchangeRate.stubs(:provider).returns(provider)
    ExchangeRate.stubs(:fallback_provider?).returns(false)
    quote = Provider::ExchangeRateConcept::Rate.new(date: Date.new(2026, 1, 1), from: "XAU", to: "USD", rate: 3_110.34768)
    provider.expects(:fetch_exchange_rate).with(from: "XAU", to: "USD", date: Date.new(2026, 1, 1)).once.returns(provider_success_response(quote))

    assert_equal :missing_price, @family.zakat_assessment(as_of: TODAY, user: @admin).status

    result = @family.zakat_assessment(as_of: TODAY, user: @admin, fetch_prices: true)

    assert_equal :hawl_incomplete, result.status
    assert_equal usd(100), result.price_per_gram
    assert_equal "provider", @family.zakat_metal_prices.sole.source
  end

  private
    def create_account(name, owner:, amount:)
      account = @family.accounts.create!(name: name, accountable: Depository.new, balance: 0, currency: "USD", owner: owner)
      account.balances.create!(date: Date.new(2025, 12, 1), currency: "USD", balance: amount, start_cash_balance: amount)
      account
    end

    def usd(amount)
      Money.new(amount, "USD")
    end

    def with_memory_cache
      original = Rails.cache
      Rails.cache = ActiveSupport::Cache::MemoryStore.new
      yield
    ensure
      Rails.cache = original
    end
end
