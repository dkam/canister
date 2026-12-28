class CreateFaceTables < ActiveRecord::Migration[8.1]
  def change
    create_table :tracklets, id: :uuid do |t|
      t.references :video, type: :uuid, null: false, foreign_key: true
      t.references :person, type: :uuid, null: true, foreign_key: true
      t.integer :shot_start_ms
      t.integer :shot_end_ms
      t.integer :start_ms
      t.integer :end_ms

      t.timestamps
    end

    create_table :face_embeddings, id: :uuid do |t|
      t.references :tracklet, type: :uuid, null: false, foreign_key: true
      t.references :person, type: :uuid, null: true, foreign_key: true
      t.integer :source_frame_ms
      t.float :quality_score
      t.float :bbox_x1
      t.float :bbox_y1
      t.float :bbox_x2
      t.float :bbox_y2
      t.text :embedding

      t.timestamps
    end
  end
end
