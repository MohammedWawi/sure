class TrackZakatEvaluationAttempts < ActiveRecord::Migration[8.1]
  def change
    change_table :zakat_settings, bulk: true do |t|
      t.datetime :evaluation_requested_at
      t.datetime :evaluation_failed_at
    end
  end
end
