class Person < ApplicationRecord
  include Filterable

  has_one_attached :image
  has_and_belongs_to_many :videos, join_table: :people_videos
  has_and_belongs_to_many :galleries
  has_and_belongs_to_many :video_markers

  # kind is prefixed so the generated `group` scope doesn't clobber AR's `group`.
  enum :kind, {person: "person", group: "group"}, prefix: :kind

  has_and_belongs_to_many :members,
    class_name: "Person",
    join_table: :group_memberships,
    foreign_key: :group_id,
    association_foreign_key: :member_id

  has_and_belongs_to_many :groups,
    class_name: "Person",
    join_table: :group_memberships,
    foreign_key: :member_id,
    association_foreign_key: :group_id

  # The faces this person is recognised by
  has_many :faces, dependent: :destroy

  attr_accessor :skip_image_validation
  validate :image_attached, unless: :skip_image_validation

  scoped_search on: [:name, :birthdate, :ethnicity]

  scope :filter_favorites, ->(favorite) { where(favorite: favorite) }

  def age(date: Date.today)
    a = date.year - birthdate.year
    a -= 1 if birthdate.month > date.month || (birthdate.month >= date.month && birthdate.day > date.day)
    a
  end

  def saved_faces = faces.includes(:video).with_attached_crop.order(created_at: :desc)

  # Makes a face their picture. It's a copy, so they keep it if the face is removed.
  def picture_from(face)
    image.attach(io: StringIO.new(face.crop.download), filename: "person_#{id}.jpg", content_type: "image/jpeg")
  end

  # The face their picture was copied from. They may have a picture from elsewhere.
  def primary_face?(face)
    image.attached? && face.crop.attached? && image.checksum == face.crop.checksum
  end

  private

  def image_attached
    errors.add(:image, "is empty") unless image.attached?
  end
end
