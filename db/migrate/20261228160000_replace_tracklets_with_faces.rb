# Faces are no longer tracked through a whole video. People are named by hand,
# from a paused frame or from the faces found in a spread of frames.
#
# Drops the old tracking data, and the unnamed people it created.
class ReplaceTrackletsWithFaces < ActiveRecord::Migration[8.1]
  class OldPerson < ActiveRecord::Base
    self.table_name = "people"
  end

  def up
    if connection.virtual_table_exists?(:vec_face_embeddings)
      raise "This database has a table that only Canister 0.2.0 or older can remove. " \
        "Start Canister 0.2.0 with it once, then this version."
    end

    # Matched on ids read through Ruby, as attachments store them as text and
    # people as blobs. A named person is kept, however they were created.
    unnamed = OldPerson.where(source: "auto", name: [nil, ""], favorite: false).pluck(:id)
    purge_attachments(ActiveStorage::Attachment.where(record_type: "Person", record_id: unnamed))
    purge_attachments(ActiveStorage::Attachment.where(record_type: "FaceEmbedding"))

    drop_table :face_embeddings
    drop_table :tracklets

    %w[people_videos galleries_people].each { |table| delete_rows(table, :person_id, unnamed) }
    %w[group_id member_id].each { |column| delete_rows("group_memberships", column, unnamed) }
    OldPerson.where(id: unnamed).delete_all
    remove_column :people, :source

    # An unnamed person who keeps appearing in one video, waiting to be named
    create_table :face_groups, id: :uuid do |t|
      t.references :video, type: :uuid, null: false, foreign_key: {to_table: :media_items}
      t.integer :appearances, null: false, default: 0
      t.timestamps
    end

    # Box coordinates are fractions of the frame, so they fit any display size
    create_table :faces, id: :uuid do |t|
      t.references :video, type: :uuid, null: false, foreign_key: {to_table: :media_items}
      t.references :person, type: :uuid, foreign_key: true
      t.references :face_group, type: :uuid, foreign_key: true
      t.integer :at_ms, null: false
      t.float :x, null: false
      t.float :y, null: false
      t.float :width, null: false
      t.float :height, null: false
      t.float :score
      t.binary :embedding, null: false
      t.timestamps
    end

    add_column :media_items, :cast_check, :string
    add_column :media_items, :cast_check_started_at, :datetime

    create_table :settings, id: :uuid do |t|
      t.boolean :visage_enabled, null: false, default: false
      t.string :visage_url
      t.timestamps
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end

  private

  def purge_attachments(attachments)
    attachments.includes(:blob).find_each do |attachment|
      blob = attachment.blob
      attachment.delete
      blob&.purge
    end
  end

  def delete_rows(table, column, ids)
    Class.new(ActiveRecord::Base) { self.table_name = table }.where(column => ids).delete_all
  end
end
