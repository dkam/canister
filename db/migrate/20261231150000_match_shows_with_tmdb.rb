# What TMDB says about shows, seasons and episodes. It's kept apart from the show's own
# details, because it can only be kept for six months.
#
# An episode's title from its file's name becomes its parsed_title, like a film's, so that
# it can be told from one that somebody typed. The search index has both, so it's filled
# again.
class MatchShowsWithTmdb < ActiveRecord::Migration[8.1]
  class Item < ActiveRecord::Base
    self.table_name = "media_items"
    self.inheritance_column = nil
  end

  class Place < ActiveRecord::Base
    self.table_name = "libraries"
    self.inheritance_column = nil
  end

  def up
    change_table :shows do |t|
      # What the files call it, while TMDB's title is shown instead
      t.string :former_title
      # How the look for it ended. Nil if there hasn't been one.
      t.string :tmdb_match
      # Why it wasn't sure, and what it could be
      t.json :tmdb_guesses
      t.json :tmdb
      t.datetime :tmdb_looked_at
    end
    # With its episodes
    add_column :seasons, :tmdb, :json

    servers = Place.where(kind: "jellyfin").ids.to_set
    episodes.pluck(:id, :title, :path, :library_id).each do |id, title, path, library_id|
      parsed = EpisodeName.title(path) or next
      title = nil if title == parsed && !servers.include?(library_id)
      Item.where(id: id).update_all(title: title, parsed_title: parsed)
    end
    index
  end

  def down
    episodes.where(title: [nil, ""]).update_all("title = parsed_title")
    episodes.update_all(parsed_title: nil)
    index
    remove_column :seasons, :tmdb
    remove_columns :shows, :former_title, :tmdb_match, :tmdb_guesses, :tmdb, :tmdb_looked_at
  end

  private

  def episodes = Item.where.not(season_id: nil)

  def index
    columns = %w[title parsed_title details path]
    execute "DELETE FROM fts_media_items"
    # The ids go in as the models write them, which isn't how the table stores them
    Item.pluck(*columns, :id).each_slice(500) do |rows|
      values = rows.map { |row| "(#{row.map { |value| connection.quote(value || "") }.join(", ")})" }
      connection.execute "INSERT INTO fts_media_items (#{columns.join(", ")}, media_item_id) VALUES #{values.join(", ")}"
    end
  end
end
