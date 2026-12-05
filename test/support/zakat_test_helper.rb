# Builds Zakat inputs for tests: accounts with a daily balance history,
# metal prices and exchange rates, in families(:empty).
module ZakatTestHelper
  def zakat_family
    families(:empty)
  end

  def enable_zakat(user, **settings)
    user.create_zakat_setting!(enabled: true, **settings)
  end

  # balances: { date => amount }, carried forward by the series.
  def zakat_account(name, owner:, balances:, type: Depository, currency: "USD")
    account = zakat_family.accounts.create!(
      name: name, owner: owner, accountable: type.new, currency: currency,
      balance: balances.values.last, status: "active"
    )
    balances.each do |date, amount|
      account.balances.create!(date: date, balance: amount, cash_balance: amount, start_cash_balance: amount, currency: currency)
    end
    account
  end

  # prices_per_gram: { date => USD per gram }
  def metal_prices(metal = "gold", prices_per_gram)
    prices_per_gram.each { |date, price| MetalPrice.create!(metal: metal, date: date, price_per_gram: price) }
  end
end
