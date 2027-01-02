# Faces in one video that look like the same person, who hasn't been named yet
class FaceGroup < ApplicationRecord
  belongs_to :video
  has_many :faces, dependent: :destroy

  scope :most_seen_first, -> { order(appearances: :desc, id: :asc) }

  # Makes several groups from one video one person, still to be named. The most seen is
  # kept, and remembers the others so that a running check knows where they went.
  def self.combine(groups)
    kept, *others = groups.sort_by { |group| -group.appearances }
    return kept if others.empty?
    raise ArgumentError, "can't combine faces from different videos" if groups.map(&:video_id).uniq.many?

    transaction do
      Face.where(face_group_id: others.map(&:id)).update_all(face_group_id: kept.id)
      kept.update!(
        appearances: groups.sum(&:appearances),
        combined_from: kept.combined_from + others.flat_map { |other| [other.id, *other.combined_from] }
      )
      # Read again, so that they don't take the faces that have just moved with them
      where(id: others.map(&:id)).destroy_all
    end
    kept.faces.reset
    kept
  end

  # Somebody said these faces are one person, so a check mustn't say otherwise
  def combined? = combined_from.any?

  def embedding
    Faces::Similarity.average(faces.map(&:embedding))
  end
end
