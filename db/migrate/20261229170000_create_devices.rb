# Apps that connect through the Jellyfin API, such as Rivulet on an Apple TV
class CreateDevices < ActiveRecord::Migration[8.1]
  def change
    create_table :devices, id: :uuid do |t|
      # Neither is set while the app waits for its code to be approved
      t.uuid :user_id
      t.string :token_digest

      t.string :name
      t.string :app
      t.string :code
      t.string :secret_digest
      t.datetime :last_seen_at
      t.timestamps

      t.index :user_id
      t.index :token_digest, unique: true
      t.index :secret_digest, unique: true
      t.index :code, unique: true
    end

    add_foreign_key :devices, :users
  end
end
