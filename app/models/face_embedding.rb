class FaceEmbedding < ApplicationRecord
  VEC_TABLE = "vec_face_embeddings".freeze
  CANDIDATE_K = 100

  belongs_to :tracklet
  belongs_to :person, optional: true

  # Cropped face thumbnail (the bbox of this embedding's source frame), kept so
  # auto-people get a face image even after the full sampled frames are purged.
  has_one_attached :crop

  # Stored as a JSON array of 512 floats.
  serialize :embedding, coder: JSON

  after_create :insert_vec
  after_destroy :delete_vec

  # kNN over the embedding pool. vec0 retrieves the nearest CANDIDATE_K rows
  # (the virtual table's own metric only governs candidate recall); the cosine
  # threshold is applied exactly in Ruby so it matches RecognitionService's
  # cosine MAX_DISTANCE regardless of how the vec0 table was created.
  def self.nearest(vec, max_distance:)
    rows = connection.select_all(sanitize_sql_array([
      "SELECT face_id FROM #{VEC_TABLE} WHERE embedding MATCH ? AND k = ? ORDER BY distance",
      vec.to_json, CANDIDATE_K
    ]))
    ids = rows.map { |r| r["face_id"] }
    return [] if ids.empty?

    where(id: ids).select { |fe| cosine_distance(vec, fe.embedding) <= max_distance }
  end

  def self.cosine_distance(a, b)
    dot = 0.0
    na = 0.0
    nb = 0.0
    a.each_index do |i|
      dot += a[i] * b[i]
      na += a[i]**2
      nb += b[i]**2
    end
    return 1.0 if na.zero? || nb.zero?

    1.0 - (dot / (Math.sqrt(na) * Math.sqrt(nb)))
  end

  private

  def insert_vec
    self.class.connection.exec_query(
      self.class.sanitize_sql_array([
        "INSERT INTO #{VEC_TABLE} (face_id, embedding) VALUES (?, ?)",
        id, embedding.to_json
      ])
    )
  end

  def delete_vec
    self.class.connection.exec_query(
      self.class.sanitize_sql_array([
        "DELETE FROM #{VEC_TABLE} WHERE face_id = ?", id
      ])
    )
  end
end
