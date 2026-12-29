# Files being copied from one library to another. A row goes when its copy is done.
class CreateFileCopies < ActiveRecord::Migration[8.1]
  def change
    create_table :file_copies, id: :uuid do |t|
      t.uuid :media_item_id, null: false
      # Where it's going
      t.uuid :library_id, null: false
      t.string :path, null: false
      # Where it's from, and what that looked like when the copy started
      t.uuid :source_file_id
      t.bigint :size
      t.string :source_version

      t.string :status, default: "waiting", null: false
      t.string :problem
      t.bigint :bytes_copied, default: 0, null: false
      t.integer :failures, default: 0, null: false
      t.string :run
      t.datetime :active_at, null: false
      t.timestamps

      t.index [:media_item_id, :library_id], unique: true
      t.index [:library_id, :path], unique: true
      t.index :source_file_id
    end

    add_foreign_key :file_copies, :media_items
    add_foreign_key :file_copies, :libraries
    add_foreign_key :file_copies, :media_files, column: :source_file_id, on_delete: :nullify
  end
end
