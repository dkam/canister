# One place that a video or image is kept. Identical files share a MediaItem, so the
# item has a MediaFile for each copy, in one library or several.
#
# The item's own library and path say which copy is the main one. It keeps them in step
# (see MediaItem#record_main_file), so change those rather than the main MediaFile.
class MediaFile < ApplicationRecord
  belongs_to :media_item
  belongs_to :library, touch: true
  # Any number of them, one for each type. A copy may have none.
  has_many :checksums, dependent: :destroy
  has_many :file_copies, foreign_key: :source_file_id, inverse_of: :source_file, dependent: :nullify

  validates :path, presence: true, uniqueness: {scope: :library_id}
  # What a media server calls the file, for kinds of library that have one
  validates :external_id, uniqueness: {scope: :library_id}, allow_nil: true

  delegate :backend, to: :library, allow_nil: true

  # Local copies first. They need no network, and FFmpeg can seek in them quickly.
  def self.local_first(files)
    files.partition { |file| file.library.local? }.flatten
  end

  # :present, :missing or :unknown
  def status
    backend.file_status(path)
  rescue => e
    Rails.logger.warn("Could not check #{path}: #{e.message}")
    :unknown
  end

  # Whether it's worth trying to play. A remote file isn't looked for, because that
  # costs a request: its library answering is enough.
  def readable?
    library.local? ? backend.file_exists?(path) : backend.available?
  end

  def record_checksum(type, value)
    checksums.find_or_initialize_by(checksum_type: type).update!(hash_value: value, hashable: media_item)
  end
end
