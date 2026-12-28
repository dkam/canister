class Tracklet < ApplicationRecord
  belongs_to :video
  belongs_to :person, optional: true
  has_many :face_embeddings, dependent: :destroy

  # Recognition assigns a Person to the tracklet; mirror it onto the embeddings
  # so RecognitionService can tally votes by FaceEmbedding#person_id.
  after_update_commit :sync_person_to_embeddings, if: :saved_change_to_person_id?

  private

  def sync_person_to_embeddings
    face_embeddings.update_all(person_id: person_id)
  end
end
