class AddStatusToLibraries < ActiveRecord::Migration[8.1]
  def change
    add_column :libraries, :status, :string, default: "active", null: false
    add_index :libraries, :status
  end
end
