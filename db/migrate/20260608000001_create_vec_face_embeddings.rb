class CreateVecFaceEmbeddings < ActiveRecord::Migration[8.1]
  def up
    # Single-line CREATE VIRTUAL TABLE — Rails' schema.rb dumper regex
    # doesn't span newlines and chokes on multi-line virtual table DDL.
    execute "CREATE VIRTUAL TABLE vec_face_embeddings USING vec0(face_id TEXT PRIMARY KEY, embedding float[512])"
  end

  def down
    execute "DROP TABLE IF EXISTS vec_face_embeddings"
  end
end
