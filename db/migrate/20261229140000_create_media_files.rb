# Every place a video or image is kept. Before this, media_items.library_id and path
# were the only record of it. They stay, as the copy that Canister counts as the main one.
#
# A checksum now belongs to the copy it was read from, as well as to the item.
class CreateMediaFiles < ActiveRecord::Migration[8.1]
  class MigrationItem < ActiveRecord::Base
    self.table_name = "media_items"
    self.inheritance_column = nil
  end

  class MigrationFile < ActiveRecord::Base
    self.table_name = "media_files"
  end

  class MigrationChecksum < ActiveRecord::Base
    self.table_name = "checksums"
  end

  def up
    create_table :media_files, id: :uuid do |t|
      t.uuid :media_item_id, null: false
      t.uuid :library_id, null: false
      t.string :path, null: false
      t.string :external_id
      t.bigint :size
      t.timestamps

      t.index [:library_id, :path], unique: true
      t.index [:library_id, :external_id], unique: true
      t.index :media_item_id
    end

    add_column :checksums, :media_file_id, :uuid
    add_index :checksums, :media_file_id
    remove_index :checksums, name: "index_checksums_unique"
    add_index :checksums, [:hashable_type, :hashable_id, :checksum_type], unique: true,
      where: "media_file_id IS NULL", name: "index_checksums_unique"
    add_index :checksums, [:media_file_id, :checksum_type], unique: true,
      where: "media_file_id IS NOT NULL", name: "index_checksums_unique_per_file"

    record_files
  end

  def down
    execute <<~SQL
      DELETE FROM checksums WHERE media_file_id IS NOT NULL AND id NOT IN
        (SELECT MIN(id) FROM checksums WHERE media_file_id IS NOT NULL GROUP BY hashable_type, hashable_id, checksum_type)
    SQL
    remove_index :checksums, name: "index_checksums_unique_per_file"
    remove_index :checksums, name: "index_checksums_unique"
    remove_index :checksums, :media_file_id
    remove_column :checksums, :media_file_id
    add_index :checksums, [:hashable_type, :hashable_id, :checksum_type], unique: true, name: "index_checksums_unique"
    drop_table :media_files
  end

  private

  def record_files
    [MigrationItem, MigrationFile, MigrationChecksum].each(&:reset_column_information)

    # Without a path there is no file to record, and nothing could have played it
    MigrationItem.where.not(library_id: nil).where.not(path: nil).select(:id, :library_id, :path, :size, :created_at).in_batches do |items|
      now = Time.current
      files = items.map { |item|
        {id: ActiveRecord::Type::Uuid.generate, media_item_id: item.id, library_id: item.library_id, path: item.path,
         size: item.size.presence&.to_i, created_at: item.created_at, updated_at: now}
      }
      MigrationFile.insert_all!(files)

      # Not in one SQL statement, because checksums.hashable_id holds an id's text and
      # the other tables hold its bytes. They never match in a join.
      files.each do |file|
        MigrationChecksum.where(hashable_type: "MediaItem", hashable_id: file[:media_item_id]).update_all(media_file_id: file[:id])
      end
    end
  end
end
