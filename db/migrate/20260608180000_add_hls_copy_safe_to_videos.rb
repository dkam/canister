class AddHlsCopySafeToVideos < ActiveRecord::Migration[8.1]
  def change
    # nil = not yet determined (treated as "not safe" → transcode);
    # true = source keyframes align to the HLS segment grid, safe to stream-copy.
    add_column :videos, :hls_copy_safe, :boolean
  end
end
