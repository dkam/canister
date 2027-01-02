# Out of 100, like a video's: each star is 20
class AddRatingToVideoMarkers < ActiveRecord::Migration[8.1]
  def change
    add_column :video_markers, :rating, :integer
  end
end
