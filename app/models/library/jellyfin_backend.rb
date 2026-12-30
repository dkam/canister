# One library of a Jellyfin server. See JellyfinServer.
#
# Files are listed and looked up through the API, and read as plain HTTP. Jellyfin knows
# a file by an id, which is kept in MediaFile#external_id. The path is where the server
# has it, and is only for people to read and to tell what kind of file it is.
class Library::JellyfinBackend < Library::HttpBackend
  # What a scan learns about a file from the server's listing
  Entry = Struct.new(:id, :size, :details, :episode, :kind)

  # Anything else, such as a home video, goes by its library
  KINDS = {"Movie" => "movie", "Episode" => "tv", "MusicVideo" => "music_video"}.freeze

  TICKS_PER_SECOND = 10_000_000.0
  PICTURE_WIDTH = 640

  def list_files(extensions:)
    @entries = {}
    @series = nil
    wanted = extensions.map(&:downcase)

    client.each_video(view_id, user_id: server.user_id) do |item|
      sources = Array(item["MediaSources"]).select { |source| readable?(source) }
      sources.each do |source|
        path = path_of(source, item)
        next unless wanted.include?(File.extname(path).downcase.delete_prefix("."))

        version = source["Name"] if sources.many?
        @entries[path] = Entry.new(source["Id"], source["Size"], details_of(item, source, version), episode_of(item, version), KINDS[item["Type"]])
      end
    end
    @entries.keys
  rescue Jellyfin::Error => e
    signed_out(e)
    Rails.logger.error "Jellyfin list_files error for #{library.name}: #{e.message}"
    @entries.keys # adding what was found is safe, as a scan never removes anything
  end

  def external_id(relative_path)
    @entries&.dig(relative_path)&.id || library.media_files.find_by(path: relative_path)&.external_id
  end

  def details(relative_path)
    @entries&.dig(relative_path)&.details || {}
  end

  def episode(relative_path)
    @entries&.dig(relative_path)&.episode
  end

  def video_kind(relative_path)
    @entries&.dig(relative_path)&.kind
  end

  # The listing says how big each file is, which saves a scan from asking
  def file_size(relative_path)
    @entries&.dig(relative_path)&.size || super
  end

  # The server's own picture: a frame of an episode, or a film's artwork
  def picture(relative_path)
    return unless (id = external_id(relative_path))

    item = client.item(id, user_id: server.user_id)
    tags = item["ImageTags"] || {}
    types = ["Thumb", ("Backdrop" if item["BackdropImageTags"].present?), "Primary"].compact
    types.rotate!(-1) if item["Type"] == "Episode"
    type = types.find { |name| name == "Backdrop" || tags[name] }
    client.image(id, type, width: PICTURE_WIDTH) if type
  rescue Jellyfin::Error => e
    Rails.logger.warn "Jellyfin picture error: #{e.message}"
    nil
  end

  # It may be on a friend's home connection
  def generates_previews?
    false
  end

  # Asked while a page is rendered, so it's what the server said last time
  def copyable?
    server.allows_downloads?
  end

  def file_exists?(relative_path)
    file_status(relative_path) == :present
  end

  def file_status(relative_path)
    return :unknown unless (id = external_id(relative_path))

    client.item(id, user_id: server.user_id)
    :present
  rescue Jellyfin::NotFound
    # Losing access to the whole library looks the same as losing the file
    populated? ? :missing : :unknown
  rescue Jellyfin::Error => e
    signed_out(e)
    Rails.logger.warn "Jellyfin file_status error: #{e.message}"
    :unknown
  end

  def populated?
    server.available_libraries.any? { |id, _| id == view_id } &&
      client.videos(view_id, user_id: server.user_id).fetch("Items", []).any?
  rescue Jellyfin::Error => e
    Rails.logger.warn "Jellyfin populated? error: #{e.message}"
    false
  end

  def probe
    server.check
  end

  def outage(fresh: false)
    reason = super
    reason && !server.signed_in? ? :signed_out : reason
  end

  def status_label
    server.signed_in? ? super : "Signed out"
  end

  # The server gives out the file without a token, but a proxy in front of it may not
  def ffmpeg_input(relative_path)
    uri = build_uri(relative_path)
    uri.query += "&#{{ApiKey: server.access_token}.to_query}" if server.signed_in?
    uri.to_s
  end

  private

  # Read afresh each time, because signing in again changes the token
  def client = server.client

  def server = library.jellyfin_server

  def view_id = library.path.split("/").last

  def signed_out(error)
    server.signed_out! if error.is_a?(Jellyfin::Unauthorized)
  end

  def authorize(request)
    request["Authorization"] = client.authorization
  end

  def build_uri(relative_path)
    id = external_id(relative_path) or raise Jellyfin::Error, "Don't know the server's id for #{relative_path}"
    client.stream_uri(id)
  end

  # A disc is a folder of files, and a remote source is only a link to somewhere else
  def readable?(source)
    source["Protocol"] == "File" && source["VideoType"] == "VideoFile" && !source["IsRemote"] &&
      source["Id"].to_s.match?(Jellyfin::Client::ID)
  end

  def path_of(source, item)
    path = source["Path"].to_s.tr("\\", "/").delete_prefix("/")
    return path if path.present?

    "#{item["Name"].to_s.tr("/", "-")} [#{source["Id"]}].#{source["Container"].to_s.split(",").first}"
  end

  # What a new video starts with, which saves reading the file to find out
  def details_of(item, source, version)
    {
      title: title_of(item, version),
      details: item["Overview"].presence,
      date: item["PremiereDate"]&.to_date,
      **format_of(source)
    }.compact
  rescue Date::Error
    {}
  end

  def title_of(item, version)
    title = item["Name"]
    # An episode's show is a record of its own. Without an id it can't be, so is named here.
    title = title_with_show(item) if item["Type"] == "Episode" && !in_show?(item)
    version ? "#{title} (#{version})" : title
  end

  def title_with_show(item)
    season, episode = item.values_at("ParentIndexNumber", "IndexNumber")
    number = format("S%02dE%02d", season, episode) if season && episode
    [item["SeriesName"].presence, number, item["Name"]].compact.join(" - ")
  end

  def in_show?(item)
    item["Type"] == "Episode" && item["SeriesName"].present? && item["SeriesId"].to_s.match?(Jellyfin::Client::ID)
  end

  def episode_of(item, version)
    return unless in_show?(item)

    former = title_with_show(item)
    Episode.new(
      show_id: item["SeriesId"], show: show_of(item),
      season_number: item["ParentIndexNumber"], number: item["IndexNumber"], last_number: item["IndexNumberEnd"],
      title: title_of(item, version), former_title: version ? "#{former} (#{version})" : former
    )
  end

  # Asked for once there's an episode, so a library of films doesn't
  def show_of(item)
    @series ||= client.series(view_id, user_id: server.user_id)
    show = @series[item["SeriesId"]] || {}
    ids = show["ProviderIds"] || {}
    {
      title: item["SeriesName"], details: show["Overview"].presence, date: date_of(show),
      tvdb_id: ids["Tvdb"], tmdb_id: ids["Tmdb"], imdb_id: ids["Imdb"],
      pictures: {poster: show.dig("ImageTags", "Primary"), backdrop: show["BackdropImageTags"]}.compact_blank.keys
    }
  end

  def date_of(show)
    show["PremiereDate"]&.to_date || (Date.new(show["ProductionYear"]) if show["ProductionYear"])
  rescue Date::Error
    nil
  end

  # Nothing unless it's all there, so that the file is probed instead
  def format_of(source)
    streams = Array(source["MediaStreams"])
    video = streams.find { |stream| stream["Type"] == "Video" }
    audio = streams.find { |stream| stream["Type"] == "Audio" }
    return {} unless video && video["Codec"] && source["RunTimeTicks"].to_i.positive?

    {
      duration: source["RunTimeTicks"] / TICKS_PER_SECOND,
      size: source["Size"],
      video_codec: video["Codec"].downcase,
      audio_codec: audio&.dig("Codec")&.downcase,
      width: video["Width"],
      height: video["Height"],
      framerate: video["RealFrameRate"] || video["AverageFrameRate"],
      bitrate: source["Bitrate"]
    }
  end
end
