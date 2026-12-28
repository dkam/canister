# Videos and images share one table, with single-table inheritance.
class CreateMediaItemsFromVideos < ActiveRecord::Migration[8.1]
  # Tables that refer to a video polymorphically
  POLYMORPHIC = {
    taggings: :taggable_type,
    checksums: :hashable_type,
    galleries: :ownable_type,
    active_storage_attachments: :record_type
  }.freeze

  # Ids stored as base36 text, which never equals the 16-byte ids they refer to.
  # Any SQL join on them, such as filtering by tag, matched nothing.
  TEXT_IDS = {taggings: :taggable_id, galleries: :ownable_id}.freeze

  def up
    rename_table :videos, :media_items
    add_column :media_items, :type, :string, null: false, default: "Video"
    add_column :media_items, :animated, :boolean, null: false, default: false
    add_index :media_items, [:type, :created_at]

    add_column :libraries, :scan_images, :boolean, null: false, default: true

    POLYMORPHIC.each { |table, column| rename_type(table, column, from: "Video", to: "MediaItem") }

    TEXT_IDS.each do |table, column|
      convert_ids(table, column) { |id| connection.quote(connection.lookup_cast_type("blob(16)").serialize(id)) }
      change_column table, column, :uuid
    end

    rebuild_search("fts_media_items", "media_item_id", from: "fts_videos", key: "video_id")
  end

  def down
    if select_value("SELECT 1 FROM media_items WHERE type <> 'Video' LIMIT 1")
      raise ActiveRecord::IrreversibleMigration, "The videos table can't hold images. Run Image.destroy_all first."
    end

    rebuild_search("fts_videos", "video_id", from: "fts_media_items", key: "media_item_id")

    TEXT_IDS.each do |table, column|
      change_column table, column, :string
      convert_ids(table, column) { |id| connection.quote(connection.lookup_cast_type("blob(16)").deserialize(id)) }
    end

    POLYMORPHIC.each { |table, column| rename_type(table, column, from: "MediaItem", to: "Video") }

    remove_column :libraries, :scan_images
    remove_index :media_items, [:type, :created_at]
    remove_column :media_items, :animated
    remove_column :media_items, :type
    rename_table :media_items, :videos
  end

  private

  def rename_type(table, column, from:, to:)
    execute "UPDATE #{table} SET #{column} = '#{to}' WHERE #{column} = '#{from}'"
  end

  # SQLite keeps whatever type of value it is given, so this works on either side
  # of the change_column.
  def convert_ids(table, column)
    select_values("SELECT DISTINCT #{column} FROM #{table} WHERE #{column} IS NOT NULL").each do |id|
      execute "UPDATE #{table} SET #{column} = #{yield id} WHERE #{column} = #{connection.quote(id.encoding == Encoding::BINARY ? ActiveModel::Type::Binary::Data.new(id) : id)}"
    end
  end

  # The search index holds ids as base36 text, so its rows can be copied over.
  def rebuild_search(table, id_column, from:, key:)
    execute "CREATE VIRTUAL TABLE #{table} USING fts5(title, details, path, #{id_column} UNINDEXED)"
    execute "INSERT INTO #{table}(title, details, path, #{id_column}) SELECT title, details, path, #{key} FROM #{from}"
    execute "DROP TABLE #{from}"
  end
end
