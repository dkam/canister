# Describes what's in Canister the way Jellyfin does. Apps leave out what they don't
# find, so only what Canister knows is here.
class JellyfinApi::Presenter
  # Jellyfin counts time in ten-millionths of a second
  TICKS = 10_000_000

  def self.user(user)
    {
      Name: user.label,
      Id: JellyfinApi::Guid.from_id(user.id),
      ServerId: JellyfinApi::Guid.server,
      HasPassword: user.password_digest.present?,
      # Apps can't delete or change anything here
      Policy: {IsAdministrator: false, IsDisabled: false, EnableContentDeletion: false, EnableContentDownloading: true,
               EnableMediaPlayback: true, EnableAllFolders: true},
      Configuration: {LatestItemsExcludes: [], HidePlayedInLatest: true}
    }
  end

  def initialize(user:, fields: nil, images: true, user_data: true)
    @user = user
    @fields = fields.to_s.downcase.split(",")
    @images = images
    @user_data = user_data
  end

  def library(library)
    {
      Name: library.name,
      Id: guid(library),
      ServerId: server,
      Type: "CollectionFolder",
      CollectionType: "movies",
      IsFolder: true,
      ImageTags: {},
      BackdropImageTags: []
    }
  end

  def tag(tag)
    {Name: tag.name, Id: guid(tag), ServerId: server, Type: "Genre", ImageTags: {}, BackdropImageTags: []}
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

  # Loads what the list needs in one go. An app can ask for a whole library at once.
  def videos(videos)
    associations = [{season: :show}]
    associations << {screenshots: {image_attachment: :blob}} if @images
    associations << :tags if @fields.include?("genres")
    videos = videos.to_a
    ActiveRecord::Associations::Preloader.new(records: videos, associations: associations).call
    watches = @user_data ? @user.watches.where(video_id: videos.map(&:id)).index_by(&:video_id) : {}
    videos.map { |video| video(video, watches[video.id]) }
  end

  # Everything there is to say about one thing
  def detail(record)
    case record
    when Library then library(record)
    when Person then person(record)
    when Tag then tag(record)
    when Video
      video(record, @user.watches.find_by(video: record), genres: true).merge(
        Studios: [record.studio].compact.map { |studio| {Name: studio.name, Id: guid(studio)} },
        People: record.people.with_attached_image.map { |person| credit(person) },
        Chapters: chapters(record),
        MediaSources: [media_source(record)]
      )
    end
  end

  def user_data(video, watch)
    watch&.association(:video)&.target = video
    {
      PlaybackPositionTicks: ticks(watch&.resume_at) || 0,
      PlayCount: watch&.play_count || 0,
      Played: watch.present? && watch.play_count.positive?,
      IsFavorite: false,
      LastPlayedDate: time(watch&.last_watched_at),
      Rating: rating(video),
      Key: guid(video),
      ItemId: guid(video)
    }.compact
  end

  def media_source(video)
    {
      Id: guid(video),
      Name: File.basename(video.source_path, ".*"),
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
      MediaStreams: streams(video)
    }.compact
  end

  private

  def video(video, watch, genres: @fields.include?("genres"))
    picture = JellyfinApi::Picture.tag(video) if @images
    item = {
      Name: video.full_title,
      SortName: video.full_title.downcase,
      Id: guid(video),
      ServerId: server,
      Type: JellyfinApi::VideoQuery::TYPE,
      MediaType: "Video",
      IsFolder: false,
      ParentId: video.library_id && JellyfinApi::Guid.from_id(video.library_id),
      Overview: video.details.presence,
      ProductionYear: video.date&.year,
      PremiereDate: date(video.date),
      DateCreated: time(video.created_at),
      CommunityRating: rating(video),
      RunTimeTicks: ticks(video.duration),
      Container: container(video),
      Width: video.width,
      Height: video.height,
      MediaSourceCount: 1,
      ProviderIds: {},
      ImageTags: {Primary: picture}.compact,
      BackdropImageTags: [picture].compact
    }
    item[:Genres] = video.tags.filter_map { |tag| tag.name.presence } if genres
    item[:UserData] = user_data(video, watch) if @user_data
    item.compact
  end

  def credit(person)
    {Name: person.name.to_s, Id: guid(person), Type: "Actor", Role: "", PrimaryImageTag: JellyfinApi::Picture.tag(person)}.compact
  end

  # Markers. A chapter runs until the next one, so where a marker ends is lost.
  def chapters(video)
    video.video_markers.includes(:tags, :people).map do |marker|
      {Name: marker.label, StartPositionTicks: ticks(marker.seconds)}
    end
  end

  # Canister only knows about the first of each. The app finds the rest in the file.
  def streams(video)
    streams = []
    if video.video_codec.present?
      streams << {Type: "Video", Codec: video.video_codec, Width: video.width, Height: video.height,
                  RealFrameRate: video.framerate&.to_f, IsDefault: true}
    end
    streams << {Type: "Audio", Codec: video.audio_codec, IsDefault: true} if video.audio_codec.present?
    streams.each_with_index.map { |stream, i| stream.merge(Index: i, IsExternal: false).compact }
  end

  # Any copy will do, as they are all the same file. Choosing one takes a query.
  def container(video) = File.extname(video.path).delete_prefix(".").downcase.presence

  # Canister rates out of 100
  def rating(video) = video.rating && video.rating / 10.0

  def ticks(seconds) = seconds && (seconds * TICKS).round

  # Apps insist on the fraction
  def time(time) = time&.utc&.iso8601(7)

  def date(date) = date && time(date.in_time_zone("UTC"))

  def guid(record) = JellyfinApi::Guid.from_id(record.id)

  def server = @server ||= JellyfinApi::Guid.server
end
