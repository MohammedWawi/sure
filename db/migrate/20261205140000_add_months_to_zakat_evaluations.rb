class AddMonthsToZakatEvaluations < ActiveRecord::Migration[8.1]
  def change
    add_column :zakat_evaluations, :months, :jsonb, default: [], null: false
  end
end
