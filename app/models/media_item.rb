# Anything in a library that is browsed, rated, tagged and searched by itself:
# a Video or an Image. Both live in the media_items table, so one query can page,
# sort and filter across them. Records that point here polymorphically (taggings,
# checksums, attachments, galleries) store "MediaItem" as the type.
class MediaItem < ApplicationRecord
  include Filterable
  include SqliteSearch
  include Taggable

  after_commit -> { broadcast_refresh_later_to(library) }, if: :library_id?

  search_scope :title, :details, :path

  validates :path, presence: true, uniqueness: {scope: :library_id}
  validates :checksums, presence: true

  has_many :checksums, as: :hashable, dependent: :destroy
  belongs_to :library, optional: true, touch: true
  belongs_to :studio, optional: true, touch: true

  # What the mixed grid can be narrowed to. A GIF is any image that moves.
  MEDIA_TYPES = {
    "video" => {type: "Video"},
    "gif" => {type: "Image", animated: true},
    "image" => {type: "Image", animated: false}
  }.freeze

  scope :media_type, ->(name) {
    conditions = MEDIA_TYPES[Array(name).first]
    conditions ? where(conditions) : none
  }
  scope :untagged, ->(_value = nil) { where.missing(:taggings) }
  scope :rating, ->(rating) { where("rating >= ?", Array(rating).first.to_i) }
  scope :library_id, ->(library_id) { where library_id: library_id }
  scope :studio_id, ->(studio_id) { where studio_id: studio_id }
  # Only videos have people, so this leaves out every image
  scope :filter_people, ->(person_ids) { where(id: Video.joins(:people).where(people: {id: person_ids}).select(:id)) }
  scope :tag_id, ->(tag_id) { joins(:tags).where(tags: {id: tag_id}).distinct }
  scope :tags, ->(tag_ids) {
    tag_ids = tag_ids.uniq

    joins(:tags)
      .where(tags: {id: tag_ids})
      .group("media_items.id")
      .having("count(taggings.tag_id) = #{tag_ids.length}")
      .distinct
  }

  def display_title
    title.presence || File.basename(path, ".*")
  end

  def media_exists?
    library ? backend.file_exists?(path) : File.exist?(path)
  end

  # :present, :missing or :unknown. Unlike media_exists?, this never reports a
  # file as gone just because its storage couldn't be reached.
  def media_status
    return backend.file_status(path) if library
    return :unknown unless path.start_with?("/")
    return :present if File.exist?(path)

    File.directory?(File.dirname(path)) ? :missing : :unknown
  rescue => e
    Rails.logger.warn("Could not check #{path}: #{e.message}")
    :unknown
  end

  def absolute_path
    return path unless library
    backend.absolute_path(path)
  end

  def backend
    library&.backend
  end

  def local?
    library.nil? || library.local?
  end

  def remote?
    library&.remote? || false
  end

  # Whether this item's storage backend is currently reachable.
  # Cached at the backend level, so callers can use it freely.
  def backend_available?
    library ? backend.available? : true
  end

  # Live-update the index card (targeted swap) and the show page (morph refresh)
  # once a screenshot, preview or thumbnail lands. Index cards subscribe to the
  # [item, :card] stream; the show page subscribes to the item's own stream.
  def broadcast_thumbnail_refresh
    name = model_name.singular
    broadcast_replace_to [self, :card],
      target: ActionView::RecordIdentifier.dom_id(self),
      partial: "shared/#{name}_card", locals: {name.to_sym => self}
    broadcast_refresh_to self
  end

  def primary_checksum
    checksums.find_by(checksum_type: :opensubtitles) || checksums.first
  end

  def checksum
    checksum_value(type: :opensubtitles)
  end

  def checksum_value(type: :opensubtitles)
    checksums.find_by(checksum_type: type)&.hash_value
  end

  def checksums_by_type
    checksums.group_by(&:checksum_type)
  end
end
