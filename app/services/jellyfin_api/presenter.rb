# Describes what's in Canister the way Jellyfin does. Apps leave out what they don't
# find, so only what Canister knows is here.
class JellyfinApi::Presenter
  # Jellyfin counts time in ten-millionths of a second
  TICKS = 10_000_000

  # What an app may keep here, and what Jellyfin starts with
  CONFIGURATION = {
    AudioLanguagePreference: "", SubtitleLanguagePreference: "", SubtitleMode: "Default",
    PlayDefaultAudioTrack: true, RememberAudioSelections: true, RememberSubtitleSelections: true
  }.freeze

  # Jellyfin's own names for subtitles that are pictures rather than text
  PICTURE_SUBTITLES = {"hdmv_pgs_subtitle" => "PGSSUB", "dvd_subtitle" => "DVDSUB", "dvb_subtitle" => "DVBSUB", "xsub" => "XSUB"}.freeze

  def self.user(user, settings: nil)
    {
      Name: user.label,
      Id: JellyfinApi::Guid.from_id(user.id),
      ServerId: JellyfinApi::Guid.server,
      HasPassword: user.password_digest.present?,
      # Apps can't delete or change anything here
      Policy: {IsAdministrator: false, IsDisabled: false, EnableContentDeletion: false, EnableContentDownloading: true,
               EnableMediaPlayback: true, EnableAllFolders: true},
      Configuration: {LatestItemsExcludes: [], HidePlayedInLatest: true, **CONFIGURATION, **settings.to_h.symbolize_keys.slice(*CONFIGURATION.keys)}
    }
  end

  def initialize(user:, fields: nil, images: true, user_data: true)
    @user = user
    @fields = fields.to_s.downcase.split(",")
    @images = images
    @user_data = user_data
  end

  # Whether a library opens as films or as shows depends on what's in it. One with both
  # has no type, and apps list everything in it as folders. A few that don't belong aren't
  # enough for that: a library that's meant for shows, by its type or its name, and is
  # mostly episodes opens as shows. The others are still found by searching.
  def libraries(libraries)
    held = MediaFile.joins(:media_item).where(library_id: libraries.map(&:id), media_items: {type: "Video"}).where("media_items.kind IS NOT 'extra'").group(:library_id)
      .pluck(:library_id, Arel.sql("COUNT(media_items.season_id)"), Arel.sql("COUNT(*)")).to_h { |id, *counts| [id, counts] }

    libraries.map do |library|
      episodes, videos = held.fetch(library.id, [0, 0])
      films = videos - episodes
      meant_for = VideoKind.of_library(library)
      type = if episodes.zero? || (meant_for == "movie" && films > episodes) then "movies"
      elsif films.zero? || (meant_for == "tv" && episodes > films) then "tvshows"
      end
      {
        Name: library.name,
        Id: guid(library),
        ServerId: server,
        Type: "CollectionFolder",
        CollectionType: type,
        IsFolder: true,
        ImageTags: {},
        BackdropImageTags: []
      }.compact
    end
  end

  def tag(tag)
    {Name: tag.name, Id: guid(tag), ServerId: server, Type: "Genre", ImageTags: {}, BackdropImageTags: []}
  end

  def studio(studio)
    {Name: studio.name, Id: guid(studio), ServerId: server, Type: "Studio", ImageTags: {}, BackdropImageTags: []}
  end

  def person(person)
    {
      Name: person.name,
      Id: guid(person),
      ServerId: server,
      Type: "Person",
      PremiereDate: date(person.birthdate),
      ImageTags: {Primary: JellyfinApi::Picture.tag(person)}.compact,
      BackdropImageTags: []
    }.compact
  end

  # A list of videos, shows and seasons. Loads what it needs in one go, because an app
  # can ask for a whole library at once.
  def items(records)
    records = records.to_a
    load(records)
    records.map { |record| item(record) }
  end

  # Everything there is to say about one thing
  def detail(record)
    case record
    when Library then libraries([record]).first
    when Person then person(record)
    when Tag then tag(record)
    when Studio then studio(record)
    when Season then items([record]).first
    when Show
      items([record]).first.merge(
        Genres: genres(record),
        People: people(Contribution.where(video_id: record.episodes.select(:id)))
      )
    when Video
      items([record]).first.merge(
        Genres: genres(record),
        Studios: [record.studio].compact.map { |studio| {Name: studio.name, Id: guid(studio)} },
        People: people(record.contributions),
        Chapters: chapters(record),
        MediaSources: [record, *(record.versions - [record])].map { |video| media_source(video) }
      )
    end
  end

  # How far someone has got in a video, a show or a season
  def user_data(record)
    load([record])
    progress(record)
  end

  # The files that can be played now, starting with this one
  def media_sources(video)
    [video, *(video.versions - [video])].select(&:backend_available?).map { |version| media_source(version) }
  end

  # Every copy is the same file, so its name comes from the main one. Choosing one that
  # can be read takes a query.
  def media_source(video)
    streams = streams(video)
    sound = streams.select { |stream| stream[:Type] == "Audio" }.max_by { |stream| stream[:IsDefault] ? 1 : 0 }
    {
      Id: guid(video),
      Name: File.basename(video.path, ".*"),
      Type: "Default",
      Protocol: "File",
      Container: container(video),
      Size: video.size.to_i.nonzero?,
      Bitrate: video.bitrate,
      RunTimeTicks: ticks(video.duration),
      IsRemote: false,
      SupportsDirectPlay: true,
      SupportsDirectStream: true,
      SupportsTranscoding: false,
      DefaultAudioStreamIndex: sound&.fetch(:Index),
      MediaStreams: streams
    }.compact
  end

  # A download that's converted to a lower quality has one audio track, and only the
  # subtitles that are text. They keep the numbers they have in the original.
  def converted_source(video, bitrate:, audio:, address:)
    subtitles = DownloadConversion.subtitles(video).pluck("index")
    source = media_source(video)
    streams = source[:MediaStreams].filter_map do |stream|
      case stream[:Type]
      when "Video" then stream.merge(Codec: "h264")
      when "Audio" then stream.merge(Codec: "aac", IsDefault: true) if audio.nil? || stream[:Index] == audio
      when "Subtitle" then stream.merge(Codec: "mov_text") if subtitles.include?(stream[:Index])
      end
    end
    source.except(:Size).merge(Container: "mp4", Bitrate: bitrate, SupportsDirectPlay: false, SupportsDirectStream: false, SupportsTranscoding: true,
      TranscodingUrl: address, TranscodingContainer: "mp4", TranscodingSubProtocol: "http", DefaultAudioStreamIndex: audio, MediaStreams: streams).compact
  end

  private

  def load(records)
    videos, shows, seasons = [Video, Show, Season].map { |kind| records.grep(kind) }
    preload(videos, [{season: :show}, (:tags if genres?), (@images ? {screenshots: {image_attachment: :blob}, movie: {poster_attachment: :blob, backdrop_attachment: :blob}} : :movie)].compact)
    preload(seasons, :show)
    preload(shows, :tags) if genres?
    seasons_of_videos = videos.filter_map(&:season)
    load_pictures((shows + (seasons + seasons_of_videos).map(&:show)).uniq(&:object_id)) if @images

    @versions = Hash.new { |_, video| [video.id] }.compare_by_identity
    load_versions(videos, seasons_of_videos)
    @files = sources? ? Video.where(id: @versions.values.flatten.uniq).index_by(&:id) : {}
    @watches = @user_data ? watches_of(videos) : {}
    @progress = progress_of(shows.map(&:id) + seasons.map(&:show_id))
  end

  def preload(records, associations)
    ActiveRecord::Associations::Preloader.new(records: records, associations: associations).call if records.any?
  end

  # A show without a picture borrows one from its newest episode
  def load_pictures(shows)
    preload(shows, [{poster_attachment: :blob}, {backdrop_attachment: :blob}])
    bare = shows.reject { |show| show.poster_attachment && show.backdrop_attachment }
    return if bare.empty?

    # SQLite takes the id from the row that has the MAX
    newest = Video.joins(:season).where(seasons: {show_id: bare.map(&:id)}).group("seasons.show_id")
      .pluck("seasons.show_id", "media_items.id", Arel.sql("MAX(media_items.created_at)"))
    videos = Video.where(id: newest.map(&:second)).includes(screenshots: {image_attachment: :blob}).index_by(&:id)
    stand_ins = newest.to_h { |show_id, id, _| [show_id, videos[id]] }
    bare.each { |show| show.stand_in = stand_ins[show.id] }
  end

  # The ids of every file of the same episode
  def load_versions(videos, seasons)
    return if seasons.empty?

    files = Video.where(season_id: seasons.map(&:id).uniq).where.not(episode_number: nil).pluck(:id, :season_id, :episode_number)
      .group_by { |_, *episode| episode }.transform_values { |found| found.map(&:first) }
    videos.each { |video| @versions[video] = files[[video.season_id, video.episode_number]] || [video.id] if video.season_id }
  end

  def watches_of(videos)
    @user.watches.where(video_id: videos.flat_map { |video| @versions[video] }.uniq).includes(:video).index_by(&:video_id)
  end

  # What's in shows and their seasons, by the id of either. Two versions of an episode
  # are one.
  Progress = Struct.new(:episodes, :played, :newest, :seasons)

  def progress_of(show_ids)
    return {} if show_ids.empty?

    episode = "COALESCE(media_items.episode_number, hex(media_items.id))"
    finished = "media_items.id IN (#{@user.watches.finished.select(:video_id).to_sql})"
    rows = JellyfinApi::ItemQuery.visible_videos.joins(:season).where(seasons: {show_id: show_ids.uniq}).group("seasons.id").pluck(
      "seasons.id", "seasons.show_id", Arel.sql("COUNT(DISTINCT #{episode})"),
      Arel.sql("COUNT(DISTINCT CASE WHEN #{finished} THEN #{episode} END)"), Arel.sql("MAX(media_items.created_at)")
    )
    rows.each_with_object({}) do |(season_id, show_id, episodes, played, newest), found|
      found[season_id] = Progress.new(episodes, played, newest)
      show = found[show_id] ||= Progress.new(0, 0, newest, 0)
      show.episodes += episodes
      show.played += played
      show.newest = [show.newest, newest].max
      show.seasons += 1
    end
  end

  def item(record)
    case record
    when Show then show(record)
    when Season then season(record)
    when Video then record.season ? episode(record) : movie(record)
    end
  end

  def movie(video)
    video(video).merge(
      Type: "Movie",
      SortName: video.display_title.downcase,
      ParentId: video.library_id && JellyfinApi::Guid.from_id(video.library_id),
      OfficialRating: video.known_movie&.certificate,
      ProviderIds: {Tmdb: video.known_movie&.tmdb_id, Imdb: video.known_movie&.imdb_id}.compact,
      BackdropImageTags: [picture(video, "Backdrop")].compact
    ).compact
  end

  def episode(video)
    season = video.season
    video(video).merge(
      Type: "Episode",
      SortName: format("%04d - %04d - %s", season.number || 9999, video.episode_number || 9999, video.display_title.downcase),
      ParentId: guid(season),
      SeasonId: guid(season),
      SeasonName: season.label,
      IndexNumber: video.episode_number,
      IndexNumberEnd: video.last_episode_number,
      ParentIndexNumber: season.number,
      BackdropImageTags: [],
      **within(season.show)
    ).compact
  end

  def season(season)
    show = season.show
    found = @progress[season.id]
    item = {
      Name: season.label,
      SortName: format("%04d", season.number || 9999),
      Id: guid(season),
      ServerId: server,
      Type: "Season",
      IsFolder: true,
      ParentId: guid(show),
      IndexNumber: season.number,
      Overview: season.tmdb&.dig("details"),
      ChildCount: found&.episodes,
      RecursiveItemCount: found&.episodes,
      DateCreated: time(season.created_at),
      ImageTags: {},
      BackdropImageTags: [],
      **within(show)
    }
    if (poster = item[:SeriesPrimaryImageTag])
      item.merge!(ParentPrimaryImageItemId: guid(show), ParentPrimaryImageTag: poster)
    end
    item[:UserData] = progress(season) if @user_data
    item.compact
  end

  def show(show)
    found = @progress[show.id]
    item = {
      Name: show.title,
      SortName: show.title.downcase,
      Id: guid(show),
      ServerId: server,
      Type: "Series",
      IsFolder: true,
      Overview: show.known_details,
      ProductionYear: show.known_date&.year,
      PremiereDate: date(show.known_date),
      DateCreated: time(show.created_at),
      DateLastContentAdded: found && time(Time.find_zone("UTC").parse(found.newest)),
      OfficialRating: show.certificate,
      CommunityRating: rating(show),
      ChildCount: found&.seasons,
      RecursiveItemCount: found&.episodes,
      ProviderIds: {Tvdb: show.tvdb_id, Tmdb: show.tmdb_id, Imdb: show.imdb_id}.compact,
      ImageTags: {Primary: picture(show, "Primary")}.compact,
      BackdropImageTags: [picture(show, "Backdrop")].compact
    }
    item[:Genres] = genres(show) if genres?
    item[:UserData] = progress(show) if @user_data
    item.compact
  end

  # What an episode or a season says about its show
  def within(show)
    backdrop = picture(show, "Backdrop")
    {
      SeriesId: guid(show),
      SeriesName: show.title,
      SeriesPrimaryImageTag: picture(show, "Primary"),
      ParentBackdropItemId: (guid(show) if backdrop),
      ParentBackdropImageTags: ([backdrop] if backdrop)
    }
  end

  # What films and episodes have in common
  def video(video)
    item = {
      Name: video.display_title,
      Id: guid(video),
      ServerId: server,
      MediaType: "Video",
      IsFolder: false,
      Overview: video.film_details,
      ProductionYear: video.release_date&.year,
      PremiereDate: date(video.release_date),
      DateCreated: time(video.created_at),
      CommunityRating: rating(video),
      RunTimeTicks: ticks(video.duration),
      Container: container(video),
      Width: video.width,
      Height: video.height,
      MediaSourceCount: @versions[video].size,
      ProviderIds: {},
      ImageTags: {Primary: picture(video, "Primary")}.compact
    }
    item[:Genres] = genres(video) if genres?
    item[:MediaSources] = [video.id, *(@versions[video] - [video.id])].filter_map { |id| @files[id] }.map { |file| media_source(file) } if sources?
    item[:UserData] = progress(video) if @user_data
    item
  end

  def progress(record)
    data = {IsFavorite: false, Rating: (rating(record) unless record.is_a?(Season)), Key: guid(record), ItemId: guid(record)}
    data.merge(record.is_a?(Video) ? video_progress(record) : folder_progress(record)).compact
  end

  # An episode has been seen if any of its versions has, and carries on from the last
  # one that was watched
  def video_progress(video)
    watches = @watches.values_at(*@versions[video]).compact
    latest = watches.max_by(&:last_watched_at)
    plays = watches.map(&:play_count).max || 0
    {
      PlaybackPositionTicks: ticks(latest&.resume_at) || 0,
      PlayCount: plays,
      Played: plays.positive?,
      LastPlayedDate: time(latest&.last_watched_at)
    }
  end

  def folder_progress(record)
    episodes, played = @progress[record.id].to_a.first(2).presence || [0, 0]
    {PlaybackPositionTicks: 0, PlayCount: 0, UnplayedItemCount: episodes - played, Played: episodes.positive? && played == episodes}
  end

  def picture(record, type) = (JellyfinApi::Picture.tag(record, type) if @images)

  def genres? = @fields.include?("genres")

  def sources? = @fields.intersect?(%w[mediasources mediastreams])

  def genres(record) = record.tags.filter_map { |tag| tag.name.presence }

  # Apps list actors as the cast, so everyone but a director is one. Someone who did
  # both is there twice, which is how Jellyfin has it.
  def people(contributions)
    kinds = contributions.distinct.pluck(:person_id, :kind).group_by(&:first).transform_values { |rows| rows.map(&:last) }
    Person.where(id: kinds.keys).with_attached_image.order(:name).flat_map do |person|
      credits = kinds[person.id].partition { |kind| kind == "director" }
      credits = {"Director" => credits.first, "Actor" => credits.last}.reject { |_type, kinds| kinds.empty? }
      credits.map do |type, kinds|
        role = kinds.include?("musician") ? "Musician" : ""
        {Name: person.name.to_s, Id: guid(person), Type: type, Role: role, PrimaryImageTag: JellyfinApi::Picture.tag(person)}.compact
      end
    end
  end

  # Markers. A chapter runs until the next one, so where a marker ends is lost.
  def chapters(video)
    video.video_markers.includes(:tags, :people).map do |marker|
      {Name: marker.label, StartPositionTicks: ticks(marker.seconds)}
    end
  end

  # Until its tracks are known there's only the first of each, and the app has to find
  # the rest in the file
  def streams(video)
    tracks = video.tracks.to_a.group_by { |track| track["type"] }
    streams = []
    if video.video_codec.present?
      streams << {Type: "Video", Codec: video.video_codec, Width: video.width, Height: video.height,
                  RealFrameRate: video.framerate&.to_f, IsDefault: true, Index: tracks["video"]&.first&.fetch("index")}
    end
    if video.tracks
      streams.concat(tracks.values_at("audio", "subtitle").flatten.compact.map { |track| track(track) })
    elsif video.audio_codec.present?
      streams << {Type: "Audio", Codec: video.audio_codec, IsDefault: true}
    end
    streams.each_with_index.map { |stream, i| {Index: i, IsExternal: false}.merge(stream.compact) }
  end

  # One of ProbeVideoJob.tracks. Its number is its place in the file.
  def track(track)
    language, title, codec = track.values_at("language", "title", "codec")
    stream = {Index: track["index"], Language: language, Title: title, IsDefault: track["default"], IsForced: track["forced"]}
    name = JellyfinApi.language(language)
    if track["type"] == "audio"
      sound = [codec&.upcase, track["layout"]&.delete_suffix("(side)")].compact.join(" ")
      stream.merge!(Type: "Audio", Codec: codec, Channels: track["channels"], ChannelLayout: track["layout"], DisplayTitle: [title || name, sound].compact_blank.join(" - "))
    else
      stream.merge!(Type: "Subtitle", Codec: PICTURE_SUBTITLES.fetch(codec, codec), IsTextSubtitleStream: !PICTURE_SUBTITLES.key?(codec), DeliveryMethod: "Embed",
        DisplayTitle: [name, title, ("Forced" if track["forced"])].compact_blank.uniq.join(" - ").presence || "Subtitles")
    end
    stream
  end

  # Any copy will do, as they are all the same file. Choosing one takes a query.
  def container(video) = File.extname(video.path).delete_prefix(".").downcase.presence

  # Canister rates out of 100
  def rating(record) = record.rating && record.rating / 10.0

  def ticks(seconds) = seconds && (seconds * TICKS).round

  # Apps insist on the fraction
  def time(time) = time&.utc&.iso8601(7)

  def date(date) = date && time(date.in_time_zone("UTC"))

  def guid(record) = JellyfinApi::Guid.from_id(record.id)

  def server = @server ||= JellyfinApi::Guid.server
end
