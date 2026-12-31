class Library < ApplicationRecord
  # None of its files can be read right now
  Unreachable = Class.new(StandardError)

  broadcasts_refreshes

  before_destroy :forget_files
  has_many :media_files
  has_many :file_copies, dependent: :destroy
  has_one :latest_scan, class_name: "Scan", dependent: :destroy

  # Where videos made from this library's markers go. Nil is the Clips library.
  belongs_to :clips_library, class_name: "Library", optional: true
  has_many :libraries_sending_clips, class_name: "Library", foreign_key: :clips_library_id, inverse_of: :clips_library, dependent: :nullify

  # Only for a Jellyfin library
  belongs_to :jellyfin_server, optional: true

  enum :kind, {local: "local", http: "http", webdav: "webdav", s3: "s3",
                jellyfin: "jellyfin", plex: "plex", dlna: "dlna"}, prefix: true

  # What its videos are, unless they or their folders say otherwise. Nil goes by the
  # library's name. See VideoKind.
  enum :default_video_kind, {movie: "movie", tv: "tv", music_video: "music_video", clip: "clip", other: "other"}, prefix: :holds
  # Folders with a type of their own, as {"Video/MusicVideos" => "music_video"}
  normalizes :folder_kinds, with: ->(kinds) { kinds.to_h.transform_keys { |folder| folder.to_s.squeeze("/").strip.gsub(%r{\A/|/\z}, "") }.compact_blank.except("") }
  validate :folder_kinds_exist, if: :folder_kinds_changed?
  after_update :sort_videos, if: -> { (saved_changes.keys & %w[default_video_kind folder_kinds name path]).any? }

  # Persisted result of the last reachability probe. Probed lazily by the
  # backend with asymmetric backoff so a down server isn't hammered. See
  # Library::Backend#available?.
  enum :reachability, {unknown: "unknown", reachable: "reachable", unreachable: "unreachable"},
    prefix: :reachability

  enum :status, {active: "active", deleting: "deleting"}, prefix: :status

  # Why its jobs are waiting. See WaitsForLibrary.
  enum :jobs_paused_reason, {missing: "missing", empty: "empty", unreadable: "unreadable",
                             not_answering: "not_answering", signed_out: "signed_out"}, prefix: :jobs_paused

  scope :jobs_paused, -> { where.not(jobs_paused_at: nil) }
  scope :visible, -> { status_active }
  scope :takes_clips, -> { status_active.kind_local.where(read_only: false) }

  # The Clips library is only for what Canister makes
  scope :takes_copies, -> { takes_clips.where.not(path: CLIPS_PATH) }

  # The library Canister keeps for clips, and the folder they go in inside any other
  CLIPS_PATH = "storage/clips"
  CLIPS_FOLDER = "clips"

  # A server's address where a bucket's name should be: http://..., a port, or an
  # IP address. None of them is allowed in a bucket's name. The same check is in
  # library_form_controller.js.
  SERVER_ADDRESS = %r{\Ahttps?:|:\d+\z|\A\d+(\.\d+){3}\z}i

  validates :name, presence: true
  validates :path, presence: true, uniqueness: {message: "%{value} is already used by another library"}
  validates :jellyfin_server, presence: true, if: :kind_jellyfin?
  validates :bucket, presence: true, if: :kind_s3?
  validates :bucket, format: {without: SERVER_ADDRESS, message: "is a server's address, which goes in Endpoint"},
    if: :kind_s3?
  validates :endpoint, format: {with: %r{\Ahttps?://[^/]+}, message: "must start with http:// or https://"},
    allow_blank: true

  normalizes :clips_library_id, with: ->(id) { id.presence }
  validate :clips_library_takes_clips, if: :clips_library_id_changed?

  # A new location/credentials invalidate the cached probe result.
  before_save :reset_reachability, if: :connection_details_changed?

  # The form asks for an S3 library's bucket and folder in two fields, but they are
  # stored as one path: s3://bucket or s3://bucket/folder.
  def self.s3_path(bucket, folder = nil)
    location = "#{bucket.to_s.strip.delete_prefix("s3://")}/#{folder.to_s.strip.delete_prefix("/")}"
    "s3://#{location.delete_suffix("/").delete_suffix("/")}"
  end

  def self.clips
    find_or_create_by!(path: CLIPS_PATH) { |library| library.assign_attributes(name: "Clips", kind: "local") }
  end

  # Everything with a copy here, which may have other copies elsewhere
  def media_items = MediaItem.library_id(id)

  def videos = Video.library_id(id)

  def images = Image.library_id(id)

  # Works out again what kind each video is. It reads no files, and leaves alone what
  # somebody chose.
  def sort_videos
    found = Video.where(library_id: id, kind_chosen: false).pluck(:id, :kind, :path, :season_id, :made_from_marker, :source_kind)
    found.group_by { |_, _, path, season_id, clip, source|
      VideoKind.from(path: path, library: self, episode: season_id.present?, clip: clip, source: source)
    }.each do |kind, videos|
      ids = videos.filter_map { |id, was| id if was != kind }
      ids.each_slice(500) { |some| Video.where(id: some).update_all(kind: kind, **(kind == "movie" ? {} : Video::NO_MOVIE)) }
      # A music video's file is named differently from a film's
      Video.parse_titles(ids)
    end
    Video.look_for_movies(self)
  end

  # The folders that hold videos and those they're in, for suggestions. The top few levels
  # are enough, because deeper ones are each for a film.
  def folders
    videos = Video.where(library_id: id).pluck(:path)
    videos.flat_map { |path| (1..2).map { |depth| path.split("/")[0..-2].first(depth).join("/") } }.uniq.compact_blank.sort.first(200)
  end

  # Items with a copy in another library stay
  def forget_files
    media_files.includes(:media_item).find_each(batch_size: 100) { |file| file.media_item.remove_file(file) }
  end

  def clips?
    path == CLIPS_PATH
  end

  def takes_clips?
    status_active? && kind_local? && !read_only?
  end

  def takes_copies?
    takes_clips? && !clips?
  end

  # The chosen library may have been made read-only since
  def clips_destination
    clips_library&.takes_clips? ? clips_library : self.class.clips
  end

  def clip_path(filename)
    clips? ? filename : File.join(CLIPS_FOLDER, filename)
  end

  def bucket
    s3_location.first
  end

  # Where it is, for people to read. A Jellyfin library's path only has ids.
  def location
    jellyfin_server&.url || path
  end

  # Made by hand before Canister could sign in to Jellyfin. There's nowhere to read its
  # files from, so all it can do is be deleted.
  def missing_server?
    kind_jellyfin? && jellyfin_server.nil?
  end

  def folder
    s3_location.second
  end

  def backend
    return Library::UnsupportedBackend.new(self) if missing_server?

    @backend ||= case kind
    when "local" then Library::LocalBackend.new(self)
    when "webdav" then Library::WebdavBackend.new(self)
    when "http" then Library::HttpBackend.new(self)
    when "s3" then Library::S3Backend.new(self)
    when "jellyfin" then Library::JellyfinBackend.new(self)
    else
      Library::UnsupportedBackend.new(self)
    end
  end

  def backend_supported?
    backend.supported?
  end

  # Whether to build the pictures shown while moving through a video. Until somebody
  # chooses, only for kinds where reading every video in full costs nothing much.
  def seek_previews
    super.nil? ? !(kind_s3? || kind_jellyfin?) : super
  end

  def scan_extensions
    scan_images? ? Canister::MEDIA_EXTENSIONS : Canister::MEDIA_EXTENSIONS - Canister::IMAGE_EXTENSIONS
  end

  def scan
    Scan.start(self)
  end

  def jobs_paused? = jobs_paused_at.present?

  # Has the jobs that read its files wait, if none of them can be read. True if so.
  # fresh: ask a server again, even if it answered a moment ago.
  def pause_jobs_if_unreachable(fresh: false)
    reason = backend.outage(fresh: fresh)
    return false unless reason

    # Several jobs can find out at once. Not validated, as it may be from before a validation.
    if self.class.where(id: id, jobs_paused_at: nil).update_all(jobs_paused_at: Time.current, jobs_paused_reason: reason) == 1
      Rails.logger.warn("Pausing the jobs of #{name}: #{reason}")
      announce_jobs
    end
    true
  end

  def resume_jobs_if_reachable
    reason = backend.outage
    update_columns(jobs_paused_reason: reason, **(reason ? {} : {jobs_paused_at: nil}))
    unless reason
      Rails.logger.info("Resuming the jobs of #{name}")
      JobQueue.release(id)
    end
    announce_jobs
  end

  # Hide the library immediately and tear it down in the background. Deleting a
  # large library destroys thousands of records one-by-one (for file cleanup),
  # which is too slow for a request and would otherwise flood the queue with
  # per-record Turbo broadcasts. See DestroyLibraryJob.
  #
  # Not validated, so that a library saved before a validation was added can go.
  def destroy_async!
    self.status = :deleting
    save!(validate: false)
    latest_scan&.stop
    DestroyLibraryJob.perform_later(id)
  end

  def local?
    kind == "local"
  end

  def remote?
    !local?
  end

  # Display status derived from the *recorded* reachability — never probes, so
  # it's safe to call per row on the index. Returns [status, label].
  def reachability_summary
    return [:unsupported, "No server"] if missing_server?
    return [:unsupported, "Unsupported"] unless backend_supported?
    return [:unreachable, "Signed out"] if kind_jellyfin? && !jellyfin_server.signed_in?
    return local_summary if local?
    return [:available, "Available"] if reachability_reachable?
    return [:unreachable, "Unreachable"] if reachability_unreachable?

    [:unknown, "Not checked"]
  end

  private

  # A folder that's there but empty has no problem of its own, except to the jobs waiting for it
  def local_summary
    return [:unreachable, "Not connected"] if jobs_paused? && backend.status == :available

    [backend.status, backend.status_label]
  end

  # Has the pages that show libraries and jobs reload
  def announce_jobs
    broadcast_refresh_to self
    broadcast_refresh_to "scans"
  end

  def folder_kinds_exist
    errors.add(:base, "Choose a type for each folder") unless folder_kinds.values.all? { |kind| self.class.default_video_kinds.key?(kind) }
  end

  def clips_library_takes_clips
    return if clips_library_id.nil? || clips_library&.takes_clips?

    errors.add(:base, "Clips can only go to a library on this server that isn't read only")
  end

  # A server's address in the bucket's place keeps its http://, so that the form
  # shows what was typed and saving it again doesn't change it.
  def s3_location
    path.to_s.match(%r{\As3://((?:https?://)?[^/]*)(?:/(.*))?\z}mi)&.captures || []
  end

  def connection_details_changed?
    will_save_change_to_path? || will_save_change_to_username? || will_save_change_to_password? ||
      will_save_change_to_endpoint? || will_save_change_to_region?
  end

  def reset_reachability
    self.reachability = "unknown"
    self.reachability_checked_at = nil
  end
end
