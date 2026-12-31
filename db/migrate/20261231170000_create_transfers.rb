# Videos on their way to somebody's device: who, what, how much of it and how fast
class CreateTransfers < ActiveRecord::Migration[8.1]
  def change
    create_table :transfers, id: :uuid do |t|
      t.uuid :video_id, null: false
      # Nil for somebody with a shared link
      t.uuid :user_id
      # Which browser, app or visitor, to recognise its next request. client is for people.
      t.string :viewer, null: false
      t.string :client, null: false
      t.string :kind, null: false
      t.string :via, null: false, default: "file"
      # Of the file. Nil if it's being converted, because nobody knows yet.
      t.bigint :size
      t.bigint :position
      t.bigint :bytes_sent, null: false, default: 0
      # Bytes a second, and where the next measurement starts from
      t.float :rate
      t.datetime :measured_at, null: false
      t.bigint :measured_bytes, null: false, default: 0
      # The latest request's
      t.string :run
      t.datetime :active_at, null: false
      t.datetime :finished_at
      t.datetime :cut_off_at
      t.timestamps

      t.index [:viewer, :video_id]
      t.index :active_at
      t.index :video_id
      t.index :user_id
    end

    add_foreign_key :transfers, :users
    add_foreign_key :transfers, :media_items, column: :video_id
  end
end
