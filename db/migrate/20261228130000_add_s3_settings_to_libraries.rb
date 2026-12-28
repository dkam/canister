class AddS3SettingsToLibraries < ActiveRecord::Migration[8.1]
  def change
    add_column :libraries, :endpoint, :string
    add_column :libraries, :region, :string
  end
end
