# The latest scan of each library: how far it has got, and whether it was stopped
class CreateScans < ActiveRecord::Migration[8.1]
  def change
    create_table :scans, id: :uuid do |t|
      t.uuid :library_id, null: false
      t.string :status, default: "waiting", null: false
      # Nil until the library's files have been listed
      t.integer :total
      t.integer :done, default: 0, null: false
      t.string :active_job_id
      t.timestamps

      t.index :library_id, unique: true
    end

    add_foreign_key :scans, :libraries
  end
end
