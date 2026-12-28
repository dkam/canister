# How far a look for who's in a video has got, and when it last got anywhere
class TrackProgressOfCastChecks < ActiveRecord::Migration[8.1]
  def change
    rename_column :media_items, :cast_check_started_at, :cast_check_active_at
    add_column :media_items, :cast_check_frames, :integer, null: false, default: 0
  end
end
