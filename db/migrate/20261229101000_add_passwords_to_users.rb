class AddPasswordsToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :username, :string
    add_column :users, :password_digest, :string
    add_index :users, :username, unique: true
    # Someone with a password has no provider
    change_column_null :users, :issuer, true
    change_column_null :users, :subject, true
  end
end
