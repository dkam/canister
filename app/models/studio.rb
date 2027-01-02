class Studio < ApplicationRecord
  has_one_attached :image
  has_many :videos

  scoped_search on: [:name]

  normalizes :name, with: ->(name) { name.strip }
  validates :name, presence: true, uniqueness: true

  # The studio with this name, ignoring case, or a new one
  def self.named(name)
    name = name.to_s.strip
    find_by(name: name) || find_by("LOWER(name) = LOWER(?)", name) || create(name: name)
  end
end
