# Anything in a library that is browsed, rated, tagged and searched by itself:
# a Video or an Image. Both live in the media_items table, so one query can page,
# sort and filter across them. Records that point here polymorphically (taggings,
# checksums, attachments, galleries) store "MediaItem" as the type.
class MediaItem < ApplicationRecord
  include Filterable
  include SqliteSearch
  include Taggable

  after_commit -> { broadcast_refresh_later_to(library) }, if: :library_id?

  search_scope :title, :parsed_title, :details, :path

  validates :path, presence: true, uniqueness: {scope: :library_id}

  # Every copy of this item's file, wherever it is. An imported item has none until a
  # scan finds its file.
  has_many :media_files, dependent: :destroy
  # Copies being made of it
  has_many :file_copies, dependent: :destroy
  has_many :checksums, as: :hashable, dependent: :destroy
  belongs_to :library, optional: true, touch: true
  belongs_to :studio, optional: true, touch: true

  # Declared after the checksums, so that they've been saved by now
  after_save :record_main_file, if: -> { library_id? && (saved_change_to_library_id? || saved_change_to_path?) }

  # What the mixed grid can be narrowed to, besides TV shows ("show"). A GIF is any
  # image that moves.
  MEDIA_TYPES = {
    "video" => {type: "Video", season_id: nil},
    "gif" => {type: "Image", animated: true},
    "image" => {type: "Image", animated: false}
  }.freeze

  scope :media_type, ->(name) {
    name = Array(name).first
    next where.not(season_id: nil) if name == "show"

    conditions = MEDIA_TYPES[name]
    conditions ? where(conditions) : none
  }
  scope :untagged, ->(_value = nil) { where.missing(:taggings) }
  scope :rating, ->(rating) { where("rating >= ?", Array(rating).first.to_i) }
  # Everything with a copy in the library, even if its main copy is in another
  scope :library_id, ->(library_id) { where(id: MediaFile.where(library_id: library_id).select(:media_item_id)) }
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

  # The same as display_title, for sorting
  FILENAME_SQL = "REPLACE(media_items.path, RTRIM(media_items.path, REPLACE(media_items.path, '/', '')), '')"
  UP_TO_LAST_DOT_SQL = "RTRIM(#{FILENAME_SQL}, REPLACE(#{FILENAME_SQL}, '.', ''))"
  DISPLAY_TITLE_SQL = "COALESCE(NULLIF(TRIM(media_items.title), ''), media_items.parsed_title, " \
    "NULLIF(SUBSTR(#{UP_TO_LAST_DOT_SQL}, 1, LENGTH(#{UP_TO_LAST_DOT_SQL}) - 1), ''), #{FILENAME_SQL})"
  private_constant :FILENAME_SQL, :UP_TO_LAST_DOT_SQL

  # When it came out, which TMDB knows for a film
  DATE_SQL = "COALESCE(media_items.date, (SELECT movies.date FROM movies WHERE movies.id = media_items.movie_id))"

  # What to sort by, as SQL. Titles are compared ignoring case.
  def self.sort_column(sort)
    {"title" => DISPLAY_TITLE_SQL, "date" => DATE_SQL}.fetch(sort) { "media_items.#{sort}" }
  end

  # The title that somebody gave it or a media server has, or else what FileTitle makes of
  # the file's name, or else that name as it is
  def display_title
    title.presence || parsed_title || File.basename(path, ".*")
  end

  # Video adds the show's, for an episode
  def full_title = display_title

  # The copy to read or play: the main one, or a local copy ahead of a remote one.
  # Copies that can't be reached are passed over. It's chosen once for each time the
  # item is loaded, so that its path and library always belong together.
  #
  # Anything that changes or deletes a file must use the item's own library and path.
  def source
    @source = nil if @source_for != [library_id, path]
    @source_for = [library_id, path]
    @source ||= choose_source
  end

  def source_path
    source.path
  end

  def reload(...)
    @source = nil
    super
  end

  def main_file?(file)
    file.library_id == library_id && file.path == path
  end

  # Forgets a copy that is gone. The item goes with its last one.
  def remove_file(file)
    transaction do
      others = media_files.where.not(id: file.id).includes(:library).to_a
      next destroy! if others.empty?

      main = main_file?(file)
      file.destroy!
      next unless main

      # Canister may delete or move a clip it made, but not somebody's copy of it
      heir = MediaFile.local_first(others).first
      update!(library: heir.library, path: heir.path, made_from_marker: false)
    end
  end

  def media_exists?
    library ? backend.file_exists?(source_path) : File.exist?(path)
  end

  # :present, :missing or :unknown. Unlike media_exists?, this never reports a
  # file as gone just because its storage couldn't be reached.
  def media_status
    return backend.file_status(source_path) if library
    return :unknown unless path.start_with?("/")
    return :present if File.exist?(path)

    File.directory?(File.dirname(path)) ? :missing : :unknown
  rescue => e
    Rails.logger.warn("Could not check #{path}: #{e.message}")
    :unknown
  end

  def absolute_path
    return path unless library
    backend.absolute_path(source_path)
  end

  def backend
    source.library&.backend
  end

  def local?
    library.nil? || source.library.local?
  end

  def remote?
    !local?
  end

  # Whether this item's storage backend is currently reachable.
  # Cached at the backend level, so callers can use it freely.
  def backend_available?
    library ? backend.available? : true
  end

  # Where failing to read the file would otherwise pass for an answer
  def check_library_reachable
    library = source.library
    raise Library::Unreachable, "#{library.name} can't be reached" if library&.backend&.outage(fresh: true)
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

  private

  def choose_source
    main = MediaFile.new(library: library, path: path)
    copies = library_id? ? media_files.includes(:library).to_a : []
    return main unless copies.many?

    copies = MediaFile.local_first(copies.partition { |file| main_file?(file) }.flatten)
    copies.find(&:readable?) || main
  end

  # Changing an item's library or path means that its main copy moved there, or that
  # another of its copies is now the main one.
  def record_main_file
    was = media_files.find_by(library_id: library_id_before_last_save, path: path_before_last_save)
    file = media_files.find_by(library_id: library_id, path: path)

    if file.nil?
      file = was || media_files.build
      file.update!(library: library, path: path)
    elsif was && was != file
      was.destroy!
    end
    checksums.where(media_file_id: nil).update_all(media_file_id: file.id)
  end
end
