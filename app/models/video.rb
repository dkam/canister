class Video < MediaItem
  include Streamable

  has_one_attached :preview_clip
  has_one_attached :sprite_image
  has_one_attached :sprite_vtt

  has_many :contributions, dependent: :delete_all
  # Someone who did two things in it has two contributions
  has_many :people, -> { distinct }, through: :contributions
  has_one :gallery, as: :ownable, dependent: :nullify
  has_many :video_markers, -> { order(seconds: :asc) }, dependent: :destroy
  # For a video made from a marker. The marker outlives it.
  has_one :source_marker, class_name: "VideoMarker", foreign_key: :promoted_video_id, inverse_of: :promoted_video, dependent: :nullify
  has_many :screenshots, dependent: :destroy
  has_many :faces, dependent: :destroy
  has_many :face_groups, dependent: :destroy

  has_many :watches, dependent: :delete_all
  has_many :transfers, dependent: :delete_all
  # Links to it for people who can't sign in
  has_many :shares, dependent: :destroy

  # Only an episode of a show has one
  belongs_to :season, optional: true
  after_destroy -> { season&.remove_if_empty }

  before_destroy :delete_converted_files

  # What TMDB says about it, if it's a film
  belongs_to :movie, optional: true

  # How the look for its film ended: found, picked by somebody, not sure which, nothing
  # like it, or taken off again by somebody, who doesn't want it found again
  enum :movie_match, {found: "found", picked: "picked", unsure: "unsure", nothing: "nothing", removed: "removed"}, prefix: true
  NO_MOVIE = {movie_id: nil, movie_match: nil, movie_guesses: nil}.freeze
  # TV that isn't in a show, because its file's name doesn't say which episode it is
  scope :unfiled, -> { kind_tv.where(season_id: nil) }
  scope :needing_a_pick, -> { kind_movie.where(movie_match: %w[unsure nothing]) }

  # What it is, which VideoKind works out unless somebody chose it (kind_chosen)
  enum :kind, {movie: "movie", tv: "tv", music_video: "music_video", extra: "extra", clip: "clip", other: "other"}, prefix: true
  KIND_NAMES = {"movie" => "Movie", "tv" => "TV", "music_video" => "Music video", "extra" => "Extra", "clip" => "Clip", "other" => "Other"}.freeze
  # What the kind depends on
  KIND_CLUES = %w[path library_id season_id made_from_marker source_kind kind_chosen].freeze
  before_save -> { self.kind = VideoKind.of(self) }, if: -> { !kind_chosen? && (new_record? || KIND_CLUES.intersect?(changed)) }

  # What its title depends on when nobody has given it one
  TITLE_CLUES = %w[path kind season_id episode_number last_episode_number made_from_marker movie_id].freeze
  # These run after the kind is set
  before_save -> { assign_attributes(NO_MOVIE) }, if: -> { movie_match && !kind_movie? }
  before_save -> { self.parsed_title = Video.parsed_title_for(**slice(*TITLE_CLUES).symbolize_keys) },
    if: -> { new_record? || TITLE_CLUES.intersect?(changed) }

  after_commit -> { MatchMovieJob.perform_later(id) }, on: [:create, :update],
    if: -> { needs_movie? && (saved_changes.keys & %w[kind duration path]).any? && probed? && Setting.current.tmdb }

  # Somebody picked the frame at picture_seconds for its picture, or went back to the usual one
  after_commit -> { GenerateScreenshotJob.set(priority: JobQueue::HURRIED_PRIORITY).perform_later(id) }, on: :update,
    if: :saved_change_to_picture_seconds?

  # Where the look for who else is in this video has got to. Nil if never asked.
  enum :cast_check, {waiting: "waiting", running: "running", done: "done", failed: "failed"}, prefix: true

  # A build of the seek-bar previews that was asked for, or that didn't work
  enum :seek_previews_build, {waiting: "waiting", failed: "failed"}, prefix: true

  scoped_search on: [:title, :parsed_title, :details, :path]
  scoped_search relation: :checksums, on: :hash_value
  scoped_search relation: :video_markers, on: :title

  # Not named after the column, because every image has that as well
  scope :video_kind, ->(kinds) { where(kind: kinds) }
  # Clips have a page of their own, so that they aren't among the films on Videos
  scope :without_clips, ->(_value = nil) { where("media_items.kind IS NOT 'clip'") }

  scope :filter_studios, ->(studio_ids) { where studio_id: studio_ids }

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
      joins(:video_markers).group("media_items.id").having("count(video_id) > 0")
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
  scope :person_id, ->(person_id) { joins(:people).where(people: {id: person_id}).distinct }

  scope :missing_gallery, -> { joins("LEFT OUTER JOIN galleries ON galleries.ownable_id = media_items.id AND galleries.ownable_type = 'MediaItem'").where("galleries.ownable_id IS NULL") }
  scope :missing_people, -> { left_outer_joins(:people).where(people: {id: nil}) }
  scope :needing_processing, -> {
    where.not(video_codec: Canister::VALID_HTML5_CODECS)
  }

  # A film or an episode that's been found has TMDB's title. Which cut a film is still comes
  # from the file. Canister named its own clips.
  def self.parsed_title_for(path:, kind:, season_id: nil, episode_number: nil, last_episode_number: nil, made_from_marker: false, movie_id: nil)
    return Season.find_by(id: season_id)&.tmdb_title(episode_number, last_episode_number) || EpisodeName.title(path) if season_id

    movie = Movie.find_by(id: movie_id) if movie_id && kind == "movie"
    return [movie.title, ("(#{movie.year})" if movie.year), FileTitle.read(path).edition].compact.join(" ") if movie&.known?

    FileTitle.parse(path, kind: kind) unless made_from_marker || path.blank?
  end

  # For videos whose kind was changed without saving each of them
  def self.parse_titles(ids)
    changed = where(id: ids).select(:id, :type, *TITLE_CLUES, :parsed_title).filter_map do |video|
      parsed = parsed_title_for(**video.slice(*TITLE_CLUES).symbolize_keys)
      video.id if parsed != video.parsed_title && video.update_columns(parsed_title: parsed)
    end
    rebuild_search_index(*changed) if changed.any?
  end

  # Asks TMDB about every film it hasn't been asked about yet, or those in one library
  def self.look_for_movies(library = nil)
    return unless Setting.current.tmdb

    films = kind_movie.where(movie_match: nil).where.not(duration: nil)
    films = films.where(library_id: library.id) if library
    films.ids.each { |id| MatchMovieJob.perform_later(id) }
  end

  def needs_movie? = kind_movie? && movie_match.nil?

  # match: "found", or "picked" if somebody chose it
  def match_movie(movie, match: "found")
    update!(movie: movie, movie_match: match, movie_guesses: nil, movie_looked_at: Time.current)
  end

  def guess_movies(reason, films)
    update!(movie: nil, movie_match: films.any? ? "unsure" : "nothing", movie_looked_at: Time.current,
      movie_guesses: {"reason" => reason, "films" => films})
  end

  def remove_movie
    update!(movie: nil, movie_match: "removed", movie_guesses: nil)
  end

  # What TMDB says, unless there's nothing to say
  def known_movie = (movie if movie&.known?)

  # A title or a description that somebody typed, or a media server gave, comes first
  def film_title = title.presence || known_movie&.title || display_title

  def film_details = details.presence || known_movie&.details || tmdb_episodes.filter_map { |episode| episode["details"] }.join("\n\n").presence

  # When it came out
  def release_date = date || known_movie&.date || Show.tmdb_date(tmdb_episodes.first&.fetch("date"))

  # What TMDB says about the episodes in it
  def tmdb_episodes = season&.tmdb_episodes(episode_number, last_episode_number) || []

  # Which cut it is, as its file's name says: "Director's Cut"
  def edition = FileTitle.read(path).edition

  # For pages that are open when its poster arrives
  def broadcast_poster
    broadcast_replace_to [self, :card], target: "poster_#{id}", partial: "shared/poster_card", locals: {video: self}
    broadcast_refresh_to self
  end

  # Other videos of the same film
  def other_cuts = movie_id ? Video.where(movie_id: movie_id).where.not(id: id).includes(:library).order(:path) : Video.none

  def show = season&.show

  def kind_name = KIND_NAMES[kind]

  # Somebody's word for which episode it is, which scans leave alone. Without a season, it's
  # among the show's other episodes.
  def choose_episode(show, season_number, number, last_number = nil)
    transaction do
      left = season
      # Being an episode makes it TV, unless somebody has said otherwise
      self.kind_chosen = false unless kind_tv?
      update!(season: show.seasons.find_or_create_by!(number: season_number), episode_number: number,
        last_episode_number: (last_number if number && last_number.to_i > number), episode_chosen: true)
      left&.remove_if_empty unless left == season
    end
  end

  # Goes back to what the file or its server says, which can be that it isn't an episode
  def forget_episode_choice
    transaction do
      left = season
      update!(season: nil, episode_number: nil, last_episode_number: nil, episode_chosen: false)
      EpisodeFiler.new(library).file(self, path)
      left&.remove_if_empty unless left == season
    end
    look_up_show
  end

  # Has TMDB asked about its show, which may have no details yet for this season
  def look_up_show
    MatchShowJob.perform_later(season.show_id, refresh: true) if season && Setting.current.tmdb
  end

  # The show that other files in its folder are from
  def likely_show
    folder = File.dirname(path)
    return if folder == "."

    beside = Video.where(library_id: library_id).where("media_items.path LIKE ? ESCAPE '\\'", "#{self.class.sanitize_sql_like(folder)}/%")
    Show.joins(seasons: :episodes).merge(beside).group("shows.id").order(Arel.sql("COUNT(*) DESC")).first
  end

  # Gives it a kind that scans leave alone, or with nil, works it out again. An episode
  # that isn't TV leaves its show.
  def choose_kind(kind)
    was = season_id
    transaction do
      filer = EpisodeFiler.new(library)
      update!(kind_chosen: kind.present?, kind: kind.presence || self.kind)
      if kind_chosen? && !kind_tv?
        filer.take_out(self)
      else
        filer.file(self, path)
      end
    end
    look_up_show unless season_id == was
  end

  # What came with this film
  def extras = FilmExtras.of(self)

  # The film that this extra came with
  def film = FilmExtras.film_of(self)

  # "S1 E2" for an episode, or "Special 3". Nil if it isn't numbered.
  def episode_label
    return unless season&.number && episode_number

    episodes = [episode_number, last_episode_number].compact.uniq.join("–")
    season.specials? ? "Special #{episodes}" : "S#{season.number} E#{episodes}"
  end

  # The title with the show's, for where nothing else says which show it's from
  def full_title
    return display_title unless season

    number = format("S%02dE%02d", season.number, episode_number) if season.number && episode_number
    [show.title, number, display_title].compact.join(" - ")
  end

  # This and any other files of the same episode, the best first
  def versions
    return [self] unless season_id && episode_number

    Video.best_first(Video.where(season_id: season_id, episode_number: episode_number).to_a)
  end

  def self.best_first(videos) = videos.sort_by { |video| [-video.height.to_i, video.id] }

  # The episode after or before this one, nil if there isn't one. Specials only lead to
  # other specials. Where an episode has several versions, it's the one in the same
  # library, or else the best.
  def next_episode = neighbour(1)

  def previous_episode = neighbour(-1)

  # Every episode after this one, nearest first
  def later_episodes = neighbours(1)

  def needs_remux?
    !File.exist?(transcode_path) &&
      Canister::VALID_HTML5_CODECS.include?(video_codec) &&
      !Canister::STREAMABLE_EXTENSIONS.include?(File.extname(source_path).downcase)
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
    backend.direct_url(source_path) if library && !transcoded?
  end

  def stream_file_size
    transcoded? ? File.size?(transcode_path) : original_file_size
  end

  # Enumerator over the bytes of an inclusive Range of the file served directly
  def each_stream_chunk(range, &block)
    return enum_for(:each_stream_chunk, range) unless block
    return each_original_chunk(range, &block) unless transcoded?

    Library::LocalBackend.stream_file(transcode_path, range, &block)
  end

  # The file as it is in the library, for apps that play more than a browser can
  def original_file_size
    library ? backend.file_size(source_path) : File.size?(path)
  end

  # Changes when the file does, so that a download isn't finished from another file
  def original_file_version
    version = backend ? backend.file_version(source_path) : File.mtime(path).to_r.to_s
    Digest::SHA256.hexdigest([id, original_file_size, version].join("/")).first(32) if version
  end

  def each_original_chunk(range, &block)
    return enum_for(:each_original_chunk, range) unless block

    if library
      backend.stream_range(source_path, range, &block)
    else
      Library::LocalBackend.stream_file(path, range, &block)
    end
  end

  # See Library::Backend#generates_previews?
  def generates_previews?
    library.nil? || backend.generates_previews?
  end

  # Whether scans and batches should build them. They can always be asked for.
  def seek_previews?
    source.library.nil? || source.library.seek_previews
  end

  def build_seek_previews
    return if sprite_vtt.attached? || building_seek_previews?

    update_columns(seek_previews_build: "waiting", seek_previews_asked_at: Time.current)
    GenerateSpriteJob.set(priority: 0).perform_later(id)
  end

  # A build whose worker was killed never reports back, so it can be asked for again
  def building_seek_previews?
    seek_previews_build_waiting? && seek_previews_asked_at.after?(6.hours.ago)
  end

  def finish_seek_previews
    update_columns(seek_previews_build: sprite_vtt.attached? ? nil : "failed")
    broadcast_replace_to self, target: "seek-previews", partial: "videos/seek_previews/panel", locals: {video: self}
  end

  def ffmpeg_input
    return path unless library
    backend.ffmpeg_input(source_path)
  end

  # Remote inputs carry a password or a signature in the URL. Swap in the plain
  # path before logging. The caller passes the input it used, because a signed URL
  # differs each time it's generated.
  def redact_ffmpeg_input(text, input:)
    text.gsub(input, source_path)
  end

  def transcode_path
    File.join(Canister::TRANSCODE_DIRECTORY, "#{id}.mp4")
  end

  def start_cast_check
    return if checking_cast?

    update_columns(cast_check: "waiting", cast_check_frames: 0, cast_check_active_at: Time.current)
    CastCheckJob.perform_later(id)
  end

  # Called as the check gets through the video's frames
  def cast_check_reached(frames)
    update_columns(cast_check: "running", cast_check_frames: frames, cast_check_active_at: Time.current)
    broadcast_cast_check
  end

  def finish_cast_check(result)
    update_columns(cast_check: result)
    broadcast_cast_check
  end

  # A check whose worker was killed never reports back, so stop waiting once it has
  # gone quiet. Three frames can take a minute or more on a slow connection.
  def checking_cast?
    return false unless cast_check_active_at

    (cast_check_running? && cast_check_active_at.after?(5.minutes.ago)) ||
      (cast_check_waiting? && cast_check_active_at.after?(1.hour.ago))
  end

  def chapter_vtt
    vtt = ["WEBVTT", ""]
    video_markers.each do |marker|
      end_time = marker.end_seconds.present? ? marker.end_seconds : marker.seconds
      vtt.push("#{get_vtt_time(marker.seconds)} --> #{get_vtt_time(end_time)}")
      vtt.push(marker.label)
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
    check_library_reachable unless metadata[:duration]
    update!(
      size: metadata[:size] || (backend ? backend.file_size(source_path) : File.size(ffmpeg_input)),
      duration: metadata[:duration],
      video_codec: metadata[:video_codec],
      audio_codec: metadata[:audio_codec],
      width: metadata[:width],
      height: metadata[:height],
      framerate: metadata[:framerate],
      bitrate: metadata[:bitrate],
      tracks: metadata[:tracks]
    )
    detect_hls_copy_safe!
  end

  # Videos scanned before Canister kept these are looked at when somebody wants them.
  # They're waiting, so it gives up soon and tries again another time.
  def learn_tracks
    return if tracks || !backend_available?

    found = ProbeVideoJob.ffprobe(ffmpeg_input, timeout: 8)[:tracks]
    update_columns(tracks: found) if found
  rescue => e
    Rails.logger.warn "Video #{id}: couldn't look for its tracks: #{e.class}"
  end

  # The sound in the file, in any number of languages. Empty until its tracks are known.
  def audio_tracks = tracks.to_a.select { |track| track["type"] == "audio" }

  # The one that players start with
  def default_audio_track = audio_tracks.find { |track| track["default"] } || audio_tracks.first

  # Records whether HLS can stream-copy this video's keyframes onto the segment
  # grid, or whether it must be re-encoded with forced keyframes. Only h264 can
  # ever be copied; everything else is transcoded for HLS regardless.
  def detect_hls_copy_safe!
    safe = video_codec == "h264" && ProbeVideoJob.keyframes_grid_aligned?(ffmpeg_input)
    check_library_reachable if video_codec == "h264" && !safe
    update_column(:hls_copy_safe, safe)
    safe
  rescue Library::Unreachable
    raise
  rescue => e
    Rails.logger.warn "Video #{id}: hls_copy_safe detection failed: #{e.class} - #{e.message}"
    update_column(:hls_copy_safe, false)
    false
  end

  private

  # Only the status, so it never disturbs a name being typed
  def broadcast_cast_check
    broadcast_replace_to self, target: "cast-check-status", partial: "videos/cast_checks/status", locals: {video: self}
  end

  def get_vtt_time(seconds)
    Time.at(seconds).gmtime.strftime("%H:%M:%S")
  end

  def neighbour(direction) = neighbours(direction).first

  def neighbours(direction)
    return Video.none unless season&.number && episode_number

    compare, order = direction.positive? ? [">", "ASC"] : ["<", "DESC"]
    from = direction.positive? ? last_episode_number || episode_number : episode_number
    videos = Video.joins(:season).where(seasons: {show_id: season.show_id}).where.not(episode_number: nil)
    videos = season.specials? ? videos.where(seasons: {number: 0}) : videos.where("seasons.number > 0")
    videos.where("(seasons.number, media_items.episode_number) #{compare} (?, ?)", season.number, from)
      .order(Arel.sql("seasons.number #{order}, media_items.episode_number #{order}"))
      .order(Arel::Nodes::Case.new.when(Video.arel_table[:library_id].eq(library_id), 0).else(1))
      .order(Arel.sql("media_items.height DESC, media_items.id"))
  end

  def delete_converted_files
    FileUtils.rm_rf(Hls::SegmentCache.dirs_of(id))
    DownloadConversion.delete_for(self)
  end
end
