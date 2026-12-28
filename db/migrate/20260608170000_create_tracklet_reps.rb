class CreateTrackletReps < ActiveRecord::Migration[8.1]
  def change
    create_table :tracklet_reps, id: :uuid do |t|
      t.references :tracklet, type: :uuid, null: false, foreign_key: true
      t.integer :t_ms
      t.float :score
      t.float :bbox_x1
      t.float :bbox_y1
      t.float :bbox_x2
      t.float :bbox_y2

      t.timestamps
    end
  end
end
