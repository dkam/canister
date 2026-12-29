# Claude, or anything else that was let in to /mcp
class CreateMcpConnections < ActiveRecord::Migration[8.1]
  def change
    create_table :mcp_connections, id: :uuid do |t|
      t.uuid :user_id, null: false
      t.string :client_id, null: false
      t.string :name, null: false

      # Between the approval and the app collecting its first token
      t.string :code_digest
      t.string :code_challenge
      t.string :redirect_uri

      t.string :token_digest
      t.datetime :token_expires_at
      t.string :refresh_digest
      t.string :previous_refresh_digest
      t.datetime :refreshed_at
      t.datetime :last_seen_at
      t.timestamps

      t.index :user_id
      t.index :code_digest, unique: true
      t.index :token_digest, unique: true
      t.index :refresh_digest, unique: true
      t.index :previous_refresh_digest, unique: true
    end

    add_foreign_key :mcp_connections, :users
  end
end
