# tracks: the sound and subtitles in a video's file, and nil until somebody has looked.
# settings: what somebody chose in a Jellyfin app, such as a language for subtitles.
class GiveVideosTracksAndDevicesSettings < ActiveRecord::Migration[8.1]
  def change
    add_column :media_items, :tracks, :json
    add_column :devices, :settings, :json
  end
end
