# Links that show one video to somebody without a sign-in
class CreateShares < ActiveRecord::Migration[8.1]
  def change
    create_table :shares, id: :uuid do |t|
      t.uuid :video_id, null: false
      t.string :token, null: false
      t.string :title, null: false
      t.datetime :expires_at
      t.string :state, default: "waiting", null: false
      t.integer :play_count, default: 0, null: false
      t.datetime :last_played_at
      t.timestamps

      t.index :token, unique: true
      t.index :video_id
      t.index :expires_at
    end

    add_foreign_key :shares, :media_items, column: :video_id
  end
end
