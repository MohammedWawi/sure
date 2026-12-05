# An earlier Zakat implementation on this fork created these tables. The
# current one replaces it with zakat_settings, zakat_account_choices,
# zakat_evaluations, zakat_hawls and metal_prices, so a database that ran
# the earlier migrations drops them; elsewhere this does nothing.
class DropPreviousZakatTables < ActiveRecord::Migration[8.1]
  def up
    drop_table :zakat_payments, if_exists: true
    drop_table :zakat_account_settings, if_exists: true
    drop_table :zakat_metal_prices, if_exists: true
    drop_table :zakat_profiles, if_exists: true
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
