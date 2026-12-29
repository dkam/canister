# A show can come from the names of files, as well as from a Jellyfin server
class LetFileNamesNameShows < ActiveRecord::Migration[8.1]
  def change
    change_column_null :show_sources, :jellyfin_server_id, true
    add_index :show_sources, :external_id, unique: true, where: "jellyfin_server_id IS NULL"
    add_column :libraries, :find_shows, :boolean, default: true, null: false
  end
end
