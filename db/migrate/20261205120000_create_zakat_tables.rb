class CreateZakatTables < ActiveRecord::Migration[8.1]
  def change
    # Daily gold and silver prices from the metal price provider, shared by
    # every family like exchange rates and security prices.
    create_table :metal_prices, id: :uuid do |t|
      t.string :metal, null: false
      t.date :date, null: false
      t.decimal :price_per_gram, precision: 19, scale: 8, null: false
      t.string :currency, null: false, default: "USD"
      t.string :source
      t.timestamps

      t.index %i[metal currency date], unique: true
      t.check_constraint "metal IN ('gold', 'silver')", name: "chk_metal_prices_metal"
      t.check_constraint "price_per_gram > 0", name: "chk_metal_prices_positive"
    end

    create_table :zakat_settings, id: :uuid do |t|
      t.references :user, type: :uuid, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.boolean :enabled, null: false, default: false
      t.string :nisab_metal, null: false, default: "gold"
      t.string :year_type, null: false, default: "lunar"
      t.string :hawl_method, null: false, default: "continuous"
      t.string :zakat_base, null: false, default: "end_value"
      t.string :ownership_basis, null: false, default: "finance_members"
      t.string :currency
      t.timestamps

      t.check_constraint "nisab_metal IN ('gold', 'silver')", name: "chk_zakat_settings_nisab_metal"
      t.check_constraint "year_type IN ('lunar', 'solar')", name: "chk_zakat_settings_year_type"
      t.check_constraint "hawl_method IN ('continuous', 'start_end')", name: "chk_zakat_settings_hawl_method"
      t.check_constraint "zakat_base IN ('end_value', 'minimum')", name: "chk_zakat_settings_zakat_base"
      t.check_constraint "ownership_basis IN ('finance_members', 'all_members')", name: "chk_zakat_settings_ownership_basis"
    end

    create_table :zakat_account_choices, id: :uuid do |t|
      t.references :user, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.references :account, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.boolean :counted, null: false
      t.decimal :percent, precision: 5, scale: 2, null: false, default: 100
      t.timestamps

      t.index %i[user_id account_id], unique: true
      t.check_constraint "percent >= 0 AND percent <= 100", name: "chk_zakat_account_choices_percent"
    end

    create_table :zakat_evaluations, id: :uuid do |t|
      t.references :user, type: :uuid, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.string :status, null: false
      t.date :as_of, null: false
      t.string :currency, null: false
      t.decimal :wealth, precision: 19, scale: 4
      t.decimal :nisab, precision: 19, scale: 4
      t.decimal :price_per_gram, precision: 19, scale: 8
      t.jsonb :settings, null: false, default: {}
      t.jsonb :lines, null: false, default: []
      t.jsonb :disclosures, null: false, default: []
      t.datetime :evaluated_at, null: false
      t.timestamps
    end

    create_table :zakat_hawls, id: :uuid do |t|
      t.references :zakat_evaluation, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.integer :position, null: false
      t.string :status, null: false
      t.date :started_on, null: false
      t.date :ends_on, null: false
      t.date :stopped_on
      t.string :stop_reason
      t.decimal :start_wealth, precision: 19, scale: 4, null: false
      t.decimal :start_nisab, precision: 19, scale: 4, null: false
      t.decimal :stop_wealth, precision: 19, scale: 4
      t.decimal :stop_nisab, precision: 19, scale: 4
      t.decimal :minimum_wealth, precision: 19, scale: 4, null: false
      t.date :minimum_on, null: false
      t.decimal :latest_wealth, precision: 19, scale: 4, null: false
      t.decimal :base, precision: 19, scale: 4, null: false
      t.decimal :rate, precision: 7, scale: 5, null: false
      t.decimal :zakat_amount, precision: 19, scale: 4, null: false
      t.timestamps

      t.index %i[zakat_evaluation_id position], unique: true
      t.check_constraint "status IN ('running', 'completed', 'broken')", name: "chk_zakat_hawls_status"
    end
  end
end
