class CreatePurchases < ActiveRecord::Migration[7.1]
  def change
    create_table :purchases do |t|
      t.string :store_name
      t.string :rut
      t.date :date
      t.decimal :total
      t.json :items

      t.timestamps
    end
  end
end
