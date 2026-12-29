# The video made from a marker, and how making it is going
class AddPromotionToVideoMarkers < ActiveRecord::Migration[8.1]
  def change
    add_reference :video_markers, :promoted_video, type: :uuid, foreign_key: {to_table: :media_items}
    add_column :video_markers, :promotion, :string
  end
end
