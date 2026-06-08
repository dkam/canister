class DropTrackletReps < ActiveRecord::Migration[8.1]
  def up
    # Reps are now embedded inline during tracking; the staging table is gone.
    # Purge the full-frame attachments it held so no blobs are orphaned.
    if table_exists?(:active_storage_attachments)
      execute(<<~SQL)
        DELETE FROM active_storage_blobs WHERE id IN (
          SELECT blob_id FROM active_storage_attachments WHERE record_type = 'TrackletRep'
        )
      SQL
      execute("DELETE FROM active_storage_attachments WHERE record_type = 'TrackletRep'")
    end

    drop_table :tracklet_reps
  end

  def down
    create_table :tracklet_reps, id: :uuid do |t|
      t.references :tracklet, type: :uuid, null: false, foreign_key: true
      t.integer :t_ms
      t.float :score
      t.float :bbox_x1
      t.float :bbox_y1
      t.float :bbox_x2
      t.float :bbox_y2
      t.text :landmarks
      t.timestamps
    end
  end
end
