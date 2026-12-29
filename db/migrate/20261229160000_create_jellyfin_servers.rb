# A Jellyfin server Canister is signed in to. Each of its libraries that's added
# becomes a Library of its own.
class CreateJellyfinServers < ActiveRecord::Migration[8.1]
  def change
    create_table :jellyfin_servers, id: :uuid do |t|
      t.string :name, null: false
      t.string :url, null: false
      t.string :jellyfin_id, null: false
      t.string :device_id, null: false
      t.string :username
      t.string :user_id
      t.string :access_token
      t.boolean :allows_downloads, default: false, null: false
      t.timestamps

      t.index :jellyfin_id, unique: true
    end

    add_column :libraries, :jellyfin_server_id, :uuid
    add_index :libraries, :jellyfin_server_id
    add_foreign_key :libraries, :jellyfin_servers
  end
end
