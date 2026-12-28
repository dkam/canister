# Faces in one video that look like the same person, who hasn't been named yet
class FaceGroup < ApplicationRecord
  belongs_to :video
  has_many :faces, dependent: :destroy

  scope :most_seen_first, -> { order(appearances: :desc, id: :asc) }

  def embedding
    Faces::Similarity.average(faces.map(&:embedding))
  end
end
