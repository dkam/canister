# Someone who hasn't been named yet, with a FaceGroup for each video they're in. A check
# makes a new one for everybody it finds. Only somebody combining them makes one of two.
class Stranger < ApplicationRecord
  has_many :face_groups, dependent: :destroy
  has_many :faces, through: :face_groups
  has_many :videos, through: :face_groups

  scope :newest_first, -> { order(id: :desc) }
  scope :older_than, ->(id) { where(arel_table[:id].lt(id)) }
  scope :with_faces, -> { includes(face_groups: [:video, {faces: {crop_attachment: :blob}}]) }

  # Makes several strangers one person, still to be named. The newest is kept.
  def self.combine(strangers)
    kept, *others = strangers.uniq.sort_by(&:id).reverse
    return kept if others.empty?

    transaction do
      FaceGroup.where(stranger: others).update_all(stranger_id: kept.id)
      kept.face_groups.reset
      # One question for each video
      kept.face_groups.includes(:faces).group_by(&:video_id).each_value { |groups| FaceGroup.combine(groups) }
      where(id: others.map(&:id)).destroy_all
    end
    kept.reload
  end

  def embedding
    Faces::Similarity.average(faces.map(&:embedding))
  end
end
