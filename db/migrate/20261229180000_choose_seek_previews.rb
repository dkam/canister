class ChooseSeekPreviews < ActiveRecord::Migration[8.1]
  def change
    # Nil leaves it to the library's kind. See Library#seek_previews.
    add_column :libraries, :seek_previews, :boolean

    add_column :media_items, :seek_previews_build, :string
    add_column :media_items, :seek_previews_asked_at, :datetime
  end
end
