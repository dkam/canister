# What FileTitle makes of the file's name, for a video without a title. The ones already
# here get theirs from their paths, without reading the files. The search index gets it
# as well, and has to be made again for that.
class GiveVideosParsedTitles < ActiveRecord::Migration[8.1]
  class Item < ActiveRecord::Base
    self.table_name = "media_items"
    self.inheritance_column = nil
  end

  def up
    add_column :media_items, :parsed_title, :string
    Item.reset_column_information

    Item.where(type: "Video", season_id: nil, made_from_marker: false).where.not(path: [nil, ""]).pluck(:id, :path, :kind).each do |id, path, kind|
      parsed = FileTitle.parse(path, kind: kind)
      Item.where(id: id).update_all(parsed_title: parsed) if parsed
    end
    index(%w[title parsed_title details path])
  end

  def down
    remove_column :media_items, :parsed_title
    Item.reset_column_information
    index(%w[title details path])
  end

  private

  def index(columns)
    execute "DROP TABLE IF EXISTS fts_media_items"
    create_virtual_table :fts_media_items, :fts5, [*columns, "media_item_id UNINDEXED"]
    # The ids go in as the models write them, which isn't how the table stores them
    Item.pluck(*columns, :id).each_slice(500) do |rows|
      values = rows.map { |row| "(#{row.map { |value| connection.quote(value || "") }.join(", ")})" }
      connection.execute "INSERT INTO fts_media_items (#{columns.join(", ")}, media_item_id) VALUES #{values.join(", ")}"
    end
  end
end
