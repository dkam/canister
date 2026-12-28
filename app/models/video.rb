class Video < ApplicationRecord
  include Filterable
  include SqliteSearch
  include Streamable
  include Taggable

  after_commit -> { broadcast_refresh_later_to(library) }, if: :library_id?

  search_scope :title, :details, :path

  validates :path, presence: true, uniqueness: {scope: :library_id}
  validates :checksums, presence: true

  has_one_attached :preview_clip
  has_one_attached :sprite_image
  has_one_attached :sprite_vtt


  has_and_belongs_to_many :people
  has_many :checksums, as: :hashable, dependent: :destroy
  has_one :gallery, as: :ownable, dependent: :nullify
  has_many :video_markers, -> { order(seconds: :asc) }, dependent: :destroy
  has_many :screenshots, dependent: :destroy
  has_many :faces, dependent: :destroy
  has_many :face_groups, dependent: :destroy
  belongs_to :library, optional: true, touch: true
  belongs_to :studio, optional: true, touch: true

  before_destroy :cleanup_hls_cache

  # Where the look for who else is in this video has got to. Nil if never asked.
  enum :cast_check, {running: "running", done: "done", failed: "failed"}, prefix: true

  scoped_search on: [:title, :details, :path]
  scoped_search relation: :checksums, on: :hash_value
  scoped_search relation: :video_markers, on: :title

  scope :filter_studios, ->(studio_ids) { where studio_id: studio_ids }
  scope :filter_people, ->(person_ids) { joins(:people).where("people.id IN (?)", person_ids).distinct }

  scope :rating, ->(rating) { where("rating = ?", rating) }
  scope :resolution, ->(resolution) {
    resolution = resolution.first if resolution.is_a?(Array)
    if resolution == "240p"
      where("height >= 240 AND height < 480")
    elsif resolution == "480p"
      where("height >= 480 AND height < 720")
    elsif resolution == "720p"
      where("height >= 720 AND height < 1080")
    elsif resolution == "1080p"
      where("height >= 1080 AND height < 2160")
    elsif resolution == "4k"
      where("height >= 2160")
    else
      where("height < 240")
    end
  }
  scope :has_markers, ->(has_markers) {
    has_markers = has_markers.first if has_markers.is_a?(Array)
    if has_markers == "true"
      joins(:video_markers).group("videos.id").having("count(video_id) > 0")
    else
      left_outer_joins(:video_markers).where(video_markers: {id: nil})
    end
  }
  scope :is_missing, ->(missing) {
    if missing.first == "gallery"
      missing_gallery
    elsif missing.first == "people"
      missing_people
    else
      where missing.first.to_sym => nil
    end
  }
  scope :studio_id, ->(studio_id) { where studio_id: studio_id }
  scope :tag_id, ->(tag_id) { joins(:tags).where("tags.id = ?", tag_id).distinct }
  scope :tags, ->(tag_ids) {
    tag_ids = tag_ids.uniq

    joins(:tags)
      .where(tags: {id: tag_ids})
      .group("videos.id")
      .having("count(taggings.tag_id) = #{tag_ids.length}")
      .distinct
  }
  scope :person_id, ->(person_id) { joins(:people).where("people.id = ?", person_id).distinct }

  scope :missing_gallery, -> { joins("LEFT OUTER JOIN galleries ON galleries.ownable_id = videos.id").where("galleries.ownable_id IS NULL") }
  scope :missing_people, -> { left_outer_joins(:people).where(people: {id: nil}) }
  scope :needing_processing, -> {
    where.not(video_codec: Canister::VALID_HTML5_CODECS)
  }

  def needs_remux?
    !File.exist?(transcode_path) &&
      Canister::VALID_HTML5_CODECS.include?(video_codec) &&
      !Canister::STREAMABLE_EXTENSIONS.include?(File.extname(path).downcase)
  end

  def needs_transcode?
    !File.exist?(transcode_path) &&
      !Canister::VALID_HTML5_CODECS.include?(video_codec)
  end

  def is_streamable
    return true if File.exist?(transcode_path)
    Canister::VALID_HTML5_CODECS.include?(video_codec)
  end

  def stream_file_path
    File.exist?(transcode_path) ? transcode_path : absolute_path
  end

  def transcoded?
    File.exist?(transcode_path)
  end

  # See Library::Backend#direct_url. A local transcode always wins.
  def direct_url
    backend.direct_url(path) if library && !transcoded?
  end

  def stream_file_size
    return backend.file_size(path) if library && !transcoded?

    File.size?(stream_file_path)
  end

  # Enumerator over the bytes of an inclusive Range of the file served directly
  def each_stream_chunk(range, &block)
    return enum_for(:each_stream_chunk, range) unless block

    if library && !transcoded?
      backend.stream_range(path, range, &block)
    else
      Library::LocalBackend.stream_file(stream_file_path, range, &block)
    end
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

  def ffmpeg_input
    return path unless library
    backend.ffmpeg_input(path)
  end

  # Remote inputs carry a password or a signature in the URL. Swap in the plain
  # path before logging. The caller passes the input it used, because a signed URL
  # differs each time it's generated.
  def redact_ffmpeg_input(text, input:)
    text.gsub(input, path)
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

  # Whether this video's storage backend is currently reachable.
  # Cached at the backend level, so callers can use it freely.
  def backend_available?
    library ? backend.available? : true
  end

  def transcode_path
    File.join(Canister::TRANSCODE_DIRECTORY, "#{id}.mp4")
  end

  def screenshot(seconds: nil, width: nil)
    ScreenshotService.generate_bytes(path: ffmpeg_input, seconds: seconds, width: width)
  end

  # Live-update the index card (targeted swap) and the show page (morph refresh)
  # once a screenshot/preview lands. Index cards subscribe to the [video, :card]
  # stream; the show page subscribes to the video's own stream.
  def broadcast_thumbnail_refresh
    broadcast_replace_to [self, :card],
      target: ActionView::RecordIdentifier.dom_id(self),
      partial: "shared/video_card", locals: { video: self }
    broadcast_refresh_to self
  end

  def start_cast_check
    return if checking_cast?

    update_columns(cast_check: "running", cast_check_started_at: Time.current)
    CastCheckJob.perform_later(id)
  end

  # A check whose worker was killed never reports back, so stop waiting for it
  def checking_cast?
    cast_check_running? && cast_check_started_at&.after?(15.minutes.ago)
  end

  # Shows the result on the video's page if it's open
  def finish_cast_check(result)
    update_columns(cast_check: result)
    broadcast_replace_to self, target: "cast-check", partial: "videos/cast_checks/panel", locals: {video: self}
  end

  def chapter_vtt
    vtt = ["WEBVTT", ""]
    video_markers.each do |marker|
      end_time = marker.end_seconds.present? ? marker.end_seconds : marker.seconds
      vtt.push("#{get_vtt_time(marker.seconds)} --> #{get_vtt_time(end_time)}")
      vtt.push(marker.title)
      vtt.push("")
    end

    vtt.join("\n")
  end

  def probed?
    duration.present?
  end

  def probe!
    return if probed?

    metadata = ProbeVideoJob.ffprobe(ffmpeg_input)
    update!(
      size: metadata[:size] || (backend ? backend.file_size(path) : File.size(ffmpeg_input)),
      duration: metadata[:duration],
      video_codec: metadata[:video_codec],
      audio_codec: metadata[:audio_codec],
      width: metadata[:width],
      height: metadata[:height],
      framerate: metadata[:framerate],
      bitrate: metadata[:bitrate]
    )
    detect_hls_copy_safe!
  end

  # Records whether HLS can stream-copy this video's keyframes onto the segment
  # grid, or whether it must be re-encoded with forced keyframes. Only h264 can
  # ever be copied; everything else is transcoded for HLS regardless.
  def detect_hls_copy_safe!
    safe = video_codec == "h264" && ProbeVideoJob.keyframes_grid_aligned?(ffmpeg_input)
    update_column(:hls_copy_safe, safe)
    safe
  rescue => e
    Rails.logger.warn "Video #{id}: hls_copy_safe detection failed: #{e.class} - #{e.message}"
    update_column(:hls_copy_safe, false)
    false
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

  def get_vtt_time(seconds)
    Time.at(seconds).gmtime.strftime("%H:%M:%S")
  end

  def cleanup_hls_cache
    hls_dir = Rails.root.join("tmp", "hls", id.to_s)
    FileUtils.rm_rf(hls_dir) if hls_dir.exist?
  end
end
