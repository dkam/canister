class Person < ApplicationRecord
  include Filterable

  has_one_attached :image
  has_and_belongs_to_many :videos, join_table: :people_videos
  has_and_belongs_to_many :galleries

  # kind is prefixed so the generated `group` scope doesn't clobber AR's `group`.
  enum :kind, {person: "person", group: "group"}, prefix: :kind
  enum :source, {manual: "manual", auto: "auto"}, prefix: :source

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

  has_many :tracklets, dependent: :nullify

  attr_accessor :skip_image_validation
  validate :image_attached, unless: -> { skip_image_validation || source_auto? }

  scoped_search on: [:name, :birthdate, :ethnicity]

  scope :filter_favorites, ->(favorite) { where(favorite: favorite) }

  def age(date: Date.today)
    a = date.year - birthdate.year
    a -= 1 if birthdate.month > date.month || (birthdate.month >= date.month && birthdate.day > date.day)
    a
  end

  private

  def image_attached
    errors.add(:image, "is empty") unless image.attached?
  end
end
