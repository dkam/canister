class CreateStrangers < ActiveRecord::Migration[8.1]
  def up
    create_table :strangers, id: :uuid do |t|
      t.timestamps
    end
    add_reference :face_groups, :stranger, type: :uuid, foreign_key: true

    # Everyone waiting to be named is somebody else, as far as anyone has said
    execute "INSERT INTO strangers (id, created_at, updated_at) SELECT id, created_at, updated_at FROM face_groups"
    execute "UPDATE face_groups SET stranger_id = id"
    change_column_null :face_groups, :stranger_id, false
  end

  def down
    remove_reference :face_groups, :stranger, foreign_key: true
    drop_table :strangers
  end
end
