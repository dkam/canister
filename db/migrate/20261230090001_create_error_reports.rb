# The latest errors, where both the web server and the job worker can write and read them
class CreateErrorReports < ActiveRecord::Migration[8.1]
  def change
    create_table :error_reports, id: :uuid do |t|
      t.string :fingerprint, null: false
      t.string :error_class, null: false
      t.text :message
      t.string :source
      t.string :location
      t.json :context
      t.uuid :media_item_id
      t.integer :occurrences, default: 1, null: false
      t.datetime :last_seen_at, null: false
      t.timestamps

      t.index :fingerprint, unique: true
      t.index :last_seen_at
      t.index :media_item_id
    end
  end
end
