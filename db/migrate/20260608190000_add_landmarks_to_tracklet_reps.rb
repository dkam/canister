class AddLandmarksToTrackletReps < ActiveRecord::Migration[8.1]
  def change
    add_column :tracklet_reps, :landmarks, :text
  end
end
