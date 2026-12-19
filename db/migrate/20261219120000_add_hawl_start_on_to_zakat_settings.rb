class AddHawlStartOnToZakatSettings < ActiveRecord::Migration[8.1]
  def change
    add_column :zakat_settings, :hawl_start_on, :date
  end
end
