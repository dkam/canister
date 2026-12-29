# A marker needs nothing but a time, so one can be dropped without stopping to
# describe it. Its main tag becomes one of its ordinary tags, and it can name people.
class SimplifyVideoMarkers < ActiveRecord::Migration[8.1]
  class Marker < ActiveRecord::Base
    self.table_name = "video_markers"
  end

  class MarkerTagging < ActiveRecord::Base
    self.table_name = "taggings"
  end

  def up
    markers = Marker.pluck(:id, :primary_tag_id)
    tagged = MarkerTagging.where(taggable_type: "VideoMarker").pluck(:taggable_id, :tag_id).to_set
    missing = markers.reject { |pair| tagged.include?(pair) }
    missing.each_slice(500) do |slice|
      MarkerTagging.insert_all!(slice.map { |marker_id, tag_id|
        {id: ActiveRecord::Type::Uuid.generate, tag_id: tag_id, taggable_type: "VideoMarker", taggable_id: marker_id}
      })
    end

    remove_reference :video_markers, :primary_tag, foreign_key: {to_table: :tags}
    change_column_null :video_markers, :title, true

    create_table :people_video_markers, id: false do |t|
      t.references :person, type: :uuid, null: false, foreign_key: true
      t.references :video_marker, type: :uuid, null: false, foreign_key: true
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
