class Person < ApplicationRecord
  include Filterable

  has_one_attached :image
  has_many :contributions, dependent: :delete_all
  # Someone who did two things in a video has two contributions to it
  has_many :videos, -> { distinct }, through: :contributions
  # Every other name they go by. Their main name is the one they're best known by.
  has_many :aliases, -> { order(:name) }, class_name: "PersonAlias", dependent: :delete_all, autosave: true, inverse_of: :person
  has_and_belongs_to_many :galleries
  has_and_belongs_to_many :video_markers

  # kind is prefixed so the generated `group` scope doesn't clobber AR's `group`.
  enum :kind, {person: "person", group: "group"}, prefix: :kind

  has_and_belongs_to_many :members, -> { order(:name) },
    class_name: "Person",
    join_table: :group_memberships,
    foreign_key: :group_id,
    association_foreign_key: :member_id

  has_and_belongs_to_many :groups, -> { order(:name) },
    class_name: "Person",
    join_table: :group_memberships,
    foreign_key: :member_id,
    association_foreign_key: :group_id

  # The faces this person is recognised by
  has_many :faces, dependent: :destroy

  validates :name, presence: true, if: :name_changed?

  # Only a group has members
  before_save -> { members.clear }, if: -> { will_save_change_to_kind?(to: "person") }

  normalizes :name, :note, with: ->(text) { text.squish.presence }

  scoped_search on: [:name, :note, :birthdate, :ethnicity]
  scoped_search relation: :aliases, on: :name

  # Everyone who goes by exactly this name, whether or not it's their main one
  scope :called, ->(name) {
    where("LOWER(people.name) = :name OR people.id IN (SELECT person_id FROM person_aliases WHERE LOWER(name) = :name)",
      name: name.to_s.squish.downcase)
  }

  # For picking someone while typing. Each word has to be in one of their names or their
  # note, and whoever is called exactly that comes first.
  scope :matching, ->(query) {
    query = query.to_s.squish
    people = query.split.inject(where.not(name: [nil, ""])) do |matches, word|
      matches.where(<<~SQL, like: "%#{sanitize_sql_like(word)}%")
        people.name LIKE :like ESCAPE '\\' OR people.note LIKE :like ESCAPE '\\'
        OR people.id IN (SELECT person_id FROM person_aliases WHERE name LIKE :like ESCAPE '\\')
      SQL
    end
    people.order(Arel.sql(sanitize_sql([<<~SQL, query: query.downcase])), :name, :created_at)
      CASE WHEN LOWER(people.name) = :query THEN 0
      WHEN people.id IN (SELECT person_id FROM person_aliases WHERE LOWER(name) = :query) THEN 1 ELSE 2 END
    SQL
  }

  scope :filter_favorites, ->(favorite) { where(favorite: favorite) }

  # Their name, with the note that tells them apart from anyone who shares it. For where
  # someone is choosing between people. Everywhere else the name is enough.
  def label = note.present? ? "#{display_name} (#{note})" : display_name

  def display_name = name.presence || "Unnamed"

  # Their aliases as text, one to a line
  def alias_names = aliases.reject(&:marked_for_destruction?).map(&:name).join("\n")

  def alias_names=(text)
    names = text.to_s.lines.map(&:squish).compact_blank.uniq(&:downcase)
    aliases.each { |known| known.mark_for_destruction unless names.include?(known.name) }
    add_aliases(names)
  end

  # Leaves out any they already go by
  def add_aliases(names)
    known = [name, *aliases.reject(&:marked_for_destruction?).map(&:name)].compact.map(&:downcase)
    names.compact_blank.uniq(&:downcase).each { |other| aliases.build(name: other) unless known.include?(other.downcase) }
  end

  # Who's in a group, as its form gives them: someone's id, or "new:" and the name of
  # someone to add. Assigning members saves them, so use this through `update`, which
  # undoes that if the rest can't be saved.
  def member_choices=(choices)
    names, ids = choices.compact_blank.partition { |choice| choice.start_with?("new:") }
    names = names.filter_map { |name| name.delete_prefix("new:").squish.presence }
    self.members = Person.where(id: ids).where.not(id: id).to_a + names.map { |name| Person.new(name: name) }
  end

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
end
