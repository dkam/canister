# Where each library's clips are saved, and which videos are clips Canister made.
# Adds the Clips library, which is where they go unless a library says otherwise.
class ChooseWhereClipsGo < ActiveRecord::Migration[8.1]
  class MigrationLibrary < ActiveRecord::Base
    self.table_name = "libraries"
  end

  def up
    add_column :libraries, :clips_library_id, :uuid
    add_index :libraries, :clips_library_id
    add_column :media_items, :made_from_marker, :boolean, default: false, null: false

    execute <<~SQL
      UPDATE media_items SET made_from_marker = TRUE
      WHERE id IN (SELECT promoted_video_id FROM video_markers WHERE promoted_video_id IS NOT NULL)
    SQL

    MigrationLibrary.reset_column_information
    MigrationLibrary.find_or_create_by!(path: "storage/clips") { |library| library.name = "Clips" }
  end

  def down
    remove_column :media_items, :made_from_marker
    remove_index :libraries, :clips_library_id
    remove_column :libraries, :clips_library_id
  end
end
