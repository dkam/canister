# When somebody picks a frame for a picture, this is where it is, in seconds.
# picture_version changes with a video's picture, and so does the picture's address.
class GiveVideosAndMarkersAPictureTime < ActiveRecord::Migration[8.1]
  def change
    add_column :media_items, :picture_seconds, :float
    add_column :media_items, :picture_version, :string
    add_column :video_markers, :picture_seconds, :float
  end
end
