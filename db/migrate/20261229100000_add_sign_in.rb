class AddSignIn < ActiveRecord::Migration[8.1]
  def change
    change_table :settings do |t|
      t.string :oidc_issuer
      t.string :oidc_client_id
      t.string :oidc_client_secret
    end

    create_table :users, id: :uuid do |t|
      t.string :issuer, null: false
      t.string :subject, null: false
      t.string :name
      t.string :email
      t.timestamps
      t.index [:issuer, :subject], unique: true
    end

    create_table :sessions, id: :uuid do |t|
      t.references :user, type: :uuid, null: false, foreign_key: true
      t.string :token, null: false, index: {unique: true}
      t.string :oidc_sid, index: true
      t.datetime :expires_at, null: false
      t.timestamps
    end
  end
end
