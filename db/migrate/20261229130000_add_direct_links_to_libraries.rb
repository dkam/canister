class AddDirectLinksToLibraries < ActiveRecord::Migration[8.1]
  def change
    add_column :libraries, :direct_links, :boolean, null: false, default: false
  end
end
