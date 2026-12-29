# TV shows and their seasons. An episode is a Video with a season.
class CreateShows < ActiveRecord::Migration[8.1]
  def change
    create_table :shows, id: :uuid do |t|
      t.string :title, null: false
      t.string :details
      t.date :date
      t.integer :rating
      # What other databases call it, which is how two servers' copies are matched
      t.string :tvdb_id
      t.string :tmdb_id
      t.string :imdb_id
      t.timestamps

      t.index :tvdb_id
      t.index :tmdb_id
      t.index :imdb_id
    end

    # What each Jellyfin server calls it
    create_table :show_sources, id: :uuid do |t|
      t.uuid :show_id, null: false
      t.uuid :jellyfin_server_id, null: false
      t.string :external_id, null: false
      t.timestamps

      t.index [:jellyfin_server_id, :external_id], unique: true
      t.index :show_id
    end
    add_foreign_key :show_sources, :shows
    add_foreign_key :show_sources, :jellyfin_servers

    create_table :seasons, id: :uuid do |t|
      t.uuid :show_id, null: false
      t.integer :number
      t.timestamps

      t.index [:show_id, :number], unique: true
    end
    add_foreign_key :seasons, :shows

    add_column :media_items, :season_id, :uuid
    add_column :media_items, :episode_number, :integer
    # For a file that holds several episodes
    add_column :media_items, :last_episode_number, :integer
    add_index :media_items, [:season_id, :episode_number]

    # Off once someone takes a show out of Continue watching, until they watch more of it
    add_column :watches, :continuing, :boolean, default: true, null: false
  end
end
