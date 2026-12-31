# Works out what kind of video a file is: a film, TV, a music video, an extra that came
# with a film, a clip made from a marker, or something else. It only looks at where the file is and what's known
# about it, so it costs nothing to ask again.
#
# From the strongest: being an episode of a show, the folders somebody gave a type
# (Library#folder_kinds), what the media server says it is, a folder named after a type,
# such as "Music Videos", and the library's own type. A video that somebody gave a type
# isn't asked about. See Video#choose_kind.
class VideoKind
  # Folders that say what's in them
  FOLDERS = {
    "movie" => /\A(?:movies|films|feature[ ._-]?films)\z/i,
    "tv" => /\A(?:tv|tv[ ._-]?shows|tv[ ._-]?series|television)\z/i,
    "music_video" => /\Amusic[ ._-]?videos?\z/i
  }.freeze
  # A library's name can have more in it, such as "TV Shows (Sam's)"
  LIBRARIES = {
    "music_video" => /\bmusic[ ._-]?videos?\b/i,
    "movie" => /\b(?:movies|films)\b/i,
    "tv" => /\b(?:tv|television|shows|series)\b/i
  }.freeze

  # Folders of what comes with a film or a show. One can hold two kinds: "Sample,Screens"
  EXTRAS_FOLDER = /\A(?:samples?|extras?|bonus|special features?|featurettes?|trailers?|interviews?|behind the scenes|deleted scenes)\z/i
  # "Sample", "film-sample", "Film (Sample)" and "Film (1982).HD-trailer", or a suffix
  # that Jellyfin and Plex use
  EXTRA_FILE = /(?:\A|[ ._(-])(?:samples?|trailers?)\)?\z|-(?:behindthescenes|deleted|featurette|interview)\z/i

  def self.of(video)
    from(path: video.path, library: video.library, episode: video.season_id?, clip: video.made_from_marker?, source: video.source_kind)
  end

  # library is anything with a name, path, default_video_kind and folder_kinds, or nil
  def self.from(path:, library:, episode: false, clip: false, source: nil)
    return "clip" if clip
    return "tv" if episode

    kind = chosen_folder(path, library) || source || named_folder(path) || of_library(library)
    # Music videos have no extras, and a media server knows its own
    (extra?(path) && kind != "music_video" && !source) ? "extra" : kind
  end

  # What a library's videos are, unless something says otherwise
  def self.of_library(library)
    return "other" unless library

    library.default_video_kind || LIBRARIES.key(LIBRARIES.values.find { |name| library.name.to_s.match?(name) }) ||
      named_folder("#{library.path}/") || "other"
  end

  # Whether a folder's name says what's in it
  def self.named?(folder) = FOLDERS.values.any? { |name| folder.match?(name) }

  def self.extras_folder?(folder) = folder.split(/[,&]/).any? { |part| part.strip.match?(EXTRAS_FOLDER) }

  def self.extra?(path)
    *folders, file = path.split("/")
    folders.any? { |folder| extras_folder?(folder) } || File.basename(file, ".*").match?(EXTRA_FILE)
  end

  # The nearest folder wins, so one inside another can differ. That goes for one named
  # after a type as well: "Video" can be films while "Video/MusicVideos" isn't.
  def self.chosen_folder(path, library)
    folders = library&.folder_kinds.to_h.select { |folder, _| path.downcase.start_with?("#{folder.downcase}/") }
    folder, kind = folders.max_by { |name, _| name.length }
    (named_folder(path[folder.length + 1..]) || kind) if folder
  end

  def self.named_folder(path)
    path.split("/", -1)[0..-2].reverse_each do |folder|
      kind, = FOLDERS.find { |_, name| folder.match?(name) }
      return kind if kind
    end
    nil
  end
  private_class_method :chosen_folder, :named_folder
end
