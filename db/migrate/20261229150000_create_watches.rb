# Where each user has got to in each video, and how often they've finished it
class CreateWatches < ActiveRecord::Migration[8.1]
  def change
    create_table :watches, id: :uuid do |t|
      t.uuid :user_id, null: false
      t.uuid :video_id, null: false
      t.float :position, default: 0.0, null: false
      t.integer :play_count, default: 0, null: false
      t.datetime :last_watched_at, null: false
      t.timestamps

      t.index [:user_id, :video_id], unique: true
      t.index [:user_id, :last_watched_at]
      t.index :video_id
    end

    add_foreign_key :watches, :users
    add_foreign_key :watches, :media_items, column: :video_id
  end
end
