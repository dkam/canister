# What TMDB says about films. Several videos can be the same film, such as two cuts of it.
class CreateMovies < ActiveRecord::Migration[8.1]
  def change
    create_table :movies, id: :uuid do |t|
      t.string :tmdb_id, null: false
      t.string :imdb_id
      # The rest is TMDB's, and is nil once it's too old to keep
      t.string :title
      t.string :original_title
      t.date :date
      t.integer :runtime
      t.string :details
      t.string :certificate
      t.json :genres, default: [], null: false
      t.json :directors, default: [], null: false
      t.json :cast, default: [], null: false
      t.string :poster_path
      t.string :backdrop_path
      t.datetime :fetched_at
      t.timestamps
      t.index :tmdb_id, unique: true
    end

    # Indexes and foreign keys as for seasons
    add_column :media_items, :movie_id, :uuid
    add_index :media_items, :movie_id
    # How the look for its film ended. Nil if there hasn't been one.
    add_column :media_items, :movie_match, :string
    add_index :media_items, :movie_match
    # Why it wasn't sure, and what it could be
    add_column :media_items, :movie_guesses, :json
    add_column :media_items, :movie_looked_at, :datetime

    # An API key or a read access token
    add_column :settings, :tmdb_key, :string
  end
end
