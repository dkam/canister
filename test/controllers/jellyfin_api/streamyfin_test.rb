require "test_helper"
require "support/show_test_helper"

# Each request here is one that Streamyfin 0.56 makes, with the parameters it sends.
# It sends a list as the same parameter several times.
class JellyfinApi::StreamyfinTest < ActionDispatch::IntegrationTest
  include ShowTestHelper

  HEADER = 'MediaBrowser Client="Streamyfin", Device="Dan%E2%80%99s%20iPhone", DeviceId="abc", Version="0.56.0"'

  setup do
    @user = User.sole
    @dir = Dir.mktmpdir("films", Rails.root.join("tmp"))
    @library = Library.create!(name: "Films", path: Pathname(@dir).relative_path_from(Rails.root).to_s)
    Library.where.not(id: @library.id).delete_all
    videos(:video).destroy!
    @film = film("Alien", duration: 7000, date: "1979-05-25", video_codec: "hevc", audio_codec: "eac3")
    @device = @user.devices.new(name: "Phone", app: "Streamyfin")
    @token = @device.connect!
  end

  teardown { FileUtils.rm_rf(@dir) }

  def film(title, path: "#{title}.mkv", content: "0123456789", **attributes)
    File.binwrite(File.join(@dir, path), content)
    Video.create!(title: title, path: path, library: @library, **attributes)
  end

  def guid(record) = JellyfinApi::Guid.from_id(record.id)

  # Lists in params are repeated, as its SDK does
  def api(verb, path, token: @token, body: nil, headers: {}, **params)
    sign_out_browser
    query = Rack::Utils.build_query(params.transform_values { |value| value.is_a?(Array) ? value.map(&:to_s) : value.to_s })
    headers = {"Authorization" => %(#{HEADER}, Token="#{token}")}.merge(headers)
    process(verb, "/jellyfin/#{path}?#{query}", headers: headers, params: body, as: (:json if body))
    response.parsed_body if response.media_type == "application/json" && response.body.present?
  end

  def names(path, **params)
    found = api(:get, path, **params)
    (found.is_a?(Hash) ? found["Items"] : found).map { |item| item["Name"] }
  end

  def show_with(seasons, title: "Lost")
    create_show(title, {}).tap do |show|
      seasons.each { |number, count| (1..count).each { |episode| create_episode(show, number, episode, library: @library) } }
    end
  end

  test "signs in with a code, which the browser can fill in" do
    started = api(:post, "QuickConnect/Initiate", token: "")
    get "/jellyfin/web/"
    assert_redirected_to "/settings/devices"

    sign_in_browser
    get settings_devices_path
    assert_select "form[data-controller=device-code] input[data-device-code-target=code]"
    post settings_devices_path, params: {code: started["Code"]}
    assert_equal "Streamyfin on Dan’s iPhone is connected.", flash[:notice]

    assert_equal true, api(:get, "QuickConnect/Connect", token: "", Secret: started["Secret"])["Authenticated"]
    result = api(:post, "Users/AuthenticateWithQuickConnect", token: "", body: {secret: started["Secret"]})
    user = api(:get, "Users/Me", token: result["AccessToken"])
    assert_equal [guid(@user), true], [user["Id"], user["Policy"]["EnableContentDownloading"]]
  end

  test "lists sent as repeated parameters" do
    show_with({1 => 2})
    assert_equal %w[Alien Lost], names("Items", recursive: true, includeItemTypes: %w[Movie Series], sortBy: %w[SortName ProductionYear], sortOrder: ["Ascending"])
    assert_equal %w[Lost Alien], names("Items", recursive: true, includeItemTypes: %w[Movie Series], sortBy: %w[IsFolder SortName], sortOrder: %w[Descending Ascending])
    brazil = film("Brazil")
    assert_equal %w[Alien Brazil], names("Items", ids: [guid(@film), guid(brazil)])
  end

  test "a library with films and shows leaves out the episodes, unless they're to be played" do
    show_with({1 => 2})
    library = {parentId: guid(@library), recursive: true, sortBy: %w[SortName ProductionYear]}
    assert_equal %w[Alien Lost], names("Items", **library, limit: 36)
    assert_equal ["Alien", "Lost 1x1", "Lost 1x2"], names("Items", **library, filters: ["IsNotFolder"], mediaTypes: ["Video"]).sort
  end

  test "filters a library by genre, certificate and letter" do
    @film.add_tag("Horror, slow")
    film("Brazil").match_movie(Movie.create!(tmdb_id: "68", title: "Brazil", certificate: "MA15+", fetched_at: Time.current))
    films = {parentId: guid(@library), recursive: true, includeItemTypes: ["Movie"], sortBy: ["SortName"]}
    assert_equal ["Horror, slow"], api(:get, "Items/Filters", parentId: guid(@library))["Genres"]
    assert_equal ["Alien"], names("Items", **films, genres: ["Horror, slow", "Comedy"])
    assert_equal ["Alien"], names("Items", **films, genres: ["Horror, slow"])
    assert_equal ["Brazil"], names("Items", **films, officialRatings: ["MA15+"])
    assert_equal ["Brazil"], names("Items", **films, nameStartsWithOrGreater: "B")
    assert_equal ["Alien"], names("Items", **films, years: [1979, 1980])
  end

  test "opens one thing by its id, with everything about it" do
    @film.people << people(:person)
    @film.video_markers.create!(seconds: 90.5, title: "The egg")
    item = api(:get, "Items", ids: [guid(@film)], fields: %w[MediaSources People Chapters])["Items"].sole
    assert_equal [1, 1, 1], item.values_at("MediaSources", "People", "Chapters").map(&:size)
  end

  test "episodes come with their files, in as few queries as one" do
    show = show_with({1 => 1})
    ask = -> { api(:get, "Shows/#{guid(show)}/Episodes", seasonId: guid(show.seasons.sole), fields: %w[MediaSources MediaStreams Overview Trickplay])["Items"] }
    assert_equal [guid(show.episodes.sole)], ask.call.sole["MediaSources"].map { |source| source["Id"] }
    few = capture_queries(&ask)
    (2..8).each { |number| create_episode(show, 1, number, library: @library) }
    assert_operator capture_queries(&ask), :<=, few + 2
  end

  test "finds the episodes either side of one" do
    show = show_with({1 => 3, 2 => 1})
    first, second, third = show.seasons.find_by(number: 1).episodes.order(:episode_number).to_a
    beside = ->(video) { names("Shows/#{guid(show)}/Episodes", adjacentTo: guid(video), limit: 3, fields: %w[MediaSources]) }
    assert_equal ["Lost 1x1", "Lost 1x2"], beside.call(first)
    assert_equal ["Lost 1x1", "Lost 1x2", "Lost 1x3"], beside.call(second)
    assert_equal ["Lost 1x2", "Lost 1x3", "Lost 2x1"], beside.call(third)
    assert_empty beside.call(@film)

    better = film("Lost 1x2", path: "better.mkv", season: second.season, episode_number: 2, height: 2160)
    [second, better].each do |playing|
      assert_equal guid(playing), api(:get, "Shows/#{guid(show)}/Episodes", adjacentTo: guid(playing), limit: 3)["Items"].second["Id"]
    end
  end

  test "pages through what to watch next without repeating it" do
    shows = %w[Dark Fargo Lost].map { |title| show_with({1 => 2}, title: title) }
    shows.each { |show| @user.watch_of(show.episodes.order(:episode_number).first).mark_finished }
    pages = [0, 2, 4].map { |start| names("Shows/NextUp", startIndex: start, limit: 2, enableResumable: false) }
    assert_equal [2, 1, 0], pages.map(&:size)
    assert_equal ["Dark 1x2", "Fargo 1x2", "Lost 1x2"], pages.flatten.sort

    films = %w[A B C].map { |title| film(title, duration: 7000) }
    films.each { |video| @user.watch_of(video).reached(600) }
    assert_equal %w[A B C], [0, 2].flat_map { |start| names("UserItems/Resume", startIndex: start, limit: 2, includeItemTypes: %w[Movie Episode]) }.sort
  end

  test "suggests films that haven't been seen" do
    @user.watch_of(film("Brazil")).mark_finished
    assert_equal ["Alien"], names("Items/Suggestions", startIndex: 0, limit: 10, mediaType: ["Video"], type: ["Movie"])
    assert_empty names("Items/Suggestions", startIndex: 10, limit: 10, mediaType: ["Video"], type: ["Movie"])
  end

  test "finds studios" do
    @film.update!(studio: Studio.new(name: "Brandywine").tap { |studio| studio.save!(validate: false) })
    studio = api(:get, "Studios", searchTerm: "brandy", limit: 10, includeItemTypes: %w[Movie Series])["Items"].sole
    assert_equal ["Alien"], names("Items", studioIds: [studio["Id"]], includeItemTypes: %w[Movie Series], recursive: true)
    assert_equal "Studio", api(:get, "Items/#{studio["Id"]}")["Type"]
  end

  test "answers for what Canister doesn't have" do
    ["MediaSegments/#{guid(@film)}", "Items/#{guid(@film)}/Collections", "Shows/Upcoming"].each { |path| assert_empty names(path) }
    assert_equal [], api(:get, "Sessions")
    api(:post, "Sessions/Capabilities/Full", body: {PlayableMediaTypes: ["Video"]})
    assert_response :no_content
  end

  test "keeps an app's choice of languages" do
    german = api(:get, "Localization/Cultures").find { |language| language["Name"] == "German" }
    assert_equal ["de", "deu", %w[deu ger]], german.values_at("TwoLetterISOLanguageName", "ThreeLetterISOLanguageName", "ThreeLetterISOLanguageNames")

    config = api(:get, "Users/Me")["Configuration"]
    assert_equal ["Default", true], config.values_at("SubtitleMode", "PlayDefaultAudioTrack")
    api(:post, "Users/Configuration", userId: guid(@user), body: config.merge(SubtitleLanguagePreference: "deu", PlayDefaultAudioTrack: false, Nonsense: 1))
    assert_response :no_content
    assert_equal ["deu", false, nil], api(:get, "Users/Me")["Configuration"].values_at("SubtitleLanguagePreference", "PlayDefaultAudioTrack", "Nonsense")
  end

  # Two sound tracks and a subtitle, with cover art
  def make_film_with_tracks(path)
    subtitles = File.join(@dir, "a.srt")
    File.write(subtitles, "1\n00:00:00,000 --> 00:00:01,000\nHello\n")
    system("ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc=s=64x64:d=1", "-f", "lavfi", "-i", "sine=d=1", "-i", subtitles,
      "-map", "0:v", "-map", "1:a", "-map", "1:a", "-map", "2:s", "-c:v", "libx264", "-c:a", "aac", "-c:s", "srt",
      "-metadata:s:a:0", "language=eng", "-metadata:s:a:1", "language=ger", "-metadata:s:a:1", "title=Commentary", "-metadata:s:s:0", "language=fre",
      "-disposition:s:0", "forced", path, exception: true)
  end

  test "offers the sound and subtitles in the file, looking once" do
    video = film("Tracks", duration: 1, video_codec: "h264", audio_codec: "aac")
    make_film_with_tracks(File.join(@dir, video.path))
    streams = api(:post, "Items/#{guid(video)}/PlaybackInfo", body: {UserId: guid(@user)})["MediaSources"].sole["MediaStreams"]
    assert_equal [["Video", 0, nil], ["Audio", 1, "eng"], ["Audio", 2, "ger"], ["Subtitle", 3, "fre"]], streams.map { |stream| stream.values_at("Type", "Index", "Language") }
    assert_equal ["French - Forced", true, "Embed", true], streams.last.values_at("DisplayTitle", "IsForced", "DeliveryMethod", "IsTextSubtitleStream")
    assert_match(/\ACommentary - AAC/, streams[2]["DisplayTitle"])

    File.write(File.join(@dir, video.path), "changed")
    source = api(:get, "Items/#{guid(video)}")["MediaSources"].sole
    assert_equal [streams, 1], source.values_at("MediaStreams", "DefaultAudioStreamIndex")
  end

  test "a scan learns the tracks as well" do
    video = film("Tracks")
    make_film_with_tracks(File.join(@dir, video.path))
    video.probe!
    assert_equal %w[video audio audio subtitle], video.reload.tracks.map { |track| track["type"] }
  end

  test "plays the version that was picked" do
    show = show_with({1 => 1})
    small = show.episodes.sole
    large = film("Lost 1x1", path: "large.mkv", season: small.season, episode_number: 1, height: 2160)
    [small, large].each do |version|
      assert_equal guid(version), api(:post, "Items/#{guid(large)}/PlaybackInfo", body: {MediaSourceId: guid(version)})["MediaSources"].first["Id"]
    end
  end

  test "downloads the original, and carries on where it was cut off" do
    source = api(:post, "Items/#{guid(@film)}/PlaybackInfo", body: {UserId: guid(@user), MediaSourceId: guid(@film), isPlayback: true})["MediaSources"].first
    assert_nil source["TranscodingUrl"], "the app downloads the original if there isn't one"
    assert_equal false, source["SupportsTranscoding"]

    download = ->(**headers) { api(:get, "Items/#{source["Id"]}/Download", ApiKey: @token, headers: headers.transform_keys { |name| name.to_s.tr("_", "-") }) }
    download.call
    etag = response.headers["ETag"]
    assert_equal ["0123456789", "10", "bytes"], [response.body, *response.headers.values_at("Content-Length", "Accept-Ranges")]
    assert_match(/\A"\h+"\z/, etag)

    download.call(Range: "bytes=4-", If_Range: etag)
    assert_equal [206, "456789", etag], [response.status, response.body, response.headers["ETag"]]

    File.binwrite(File.join(@dir, @film.path), "abcdefghijkl")
    download.call(Range: "bytes=4-", If_Range: etag)
    assert_equal [200, "abcdefghijkl"], [response.status, response.body], "the rest of another file would spoil it"
  end

  # What it asks before a download at a chosen quality, and before playing
  def playback_info(video, bitrate: 2_000_000, protocol: "http", **body)
    profile = {TranscodingProfiles: [{Type: "Video", Context: "Streaming", Protocol: protocol, Container: "mp4", VideoCodec: "h264,hevc", AudioCodec: "aac,mp3"}, {Type: "Audio", Protocol: "http", Container: "mp3"}]}
    api(:post, "Items/#{guid(video)}/PlaybackInfo", body: {UserId: guid(@user), MediaSourceId: guid(video), MaxStreamingBitrate: bitrate, DeviceProfile: profile, **body}.compact)["MediaSources"].first
  end

  test "downloads a smaller copy when a lower quality is chosen" do
    path = File.join(@dir, "Real.mkv")
    system("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24:duration=2", "-f", "lavfi", "-i", "sine=440:duration=2",
      "-c:v", "libx264", "-preset", "ultrafast", "-c:a", "aac", path, exception: true)
    video = film("Real", content: File.binread(path), duration: 2, bitrate: 8_000_000, video_codec: "h264", tracks: [
      {"index" => 0, "type" => "video", "codec" => "h264"}, {"index" => 1, "type" => "audio", "codec" => "aac"},
      {"index" => 2, "type" => "subtitle", "codec" => "hdmv_pgs_subtitle"}
    ])

    Dir.mktmpdir do |folder|
      stub_const(Canister, :TRANSCODE_DIRECTORY, folder) do
        source = playback_info(video, AudioStreamIndex: 1, SubtitleStreamIndex: -1)
        assert_equal [true, false, "mp4"], source.values_at("SupportsTranscoding", "SupportsDirectPlay", "Container")
        assert_equal %w[Video Audio], source["MediaStreams"].pluck("Type"), "subtitles that are pictures can't come along"
        assert_empty Dir.children(folder), "the app asks about every episode of a season before it downloads one"

        # iOS fetches the address without the app, so nothing but the address says who it is
        sign_out_browser
        get "/jellyfin#{source["TranscodingUrl"]}"
        assert_equal [200, "video/mp4"], [response.status, response.headers["Content-Type"]]
        whole = response.body.b
        assert_equal "ftyp", whole[4, 4]
        transfer = Transfer.sole
        assert_equal ["download", whole.bytesize, whole.bytesize, :finished], [transfer.kind, transfer.size, transfer.position, transfer.state]

        get "/jellyfin#{source["TranscodingUrl"]}", headers: {"Range" => "bytes=100-"}
        assert_equal [206, whole.byteslice(100..)], [response.status, response.body.b], "it's an ordinary file once it's finished"

        get "/jellyfin#{source["TranscodingUrl"].sub(@token, "wrong")}"
        assert_response :unauthorized
      end
    end
  end

  test "gets the original for a quality it already has, or to play" do
    @film.update!(bitrate: 5_000_000)
    assert_nil playback_info(@film, bitrate: 8_000_000)["TranscodingUrl"]
    assert_nil playback_info(@film, bitrate: nil)["TranscodingUrl"]
    assert_nil playback_info(@film, protocol: "hls")["TranscodingUrl"]
    assert playback_info(@film)["TranscodingUrl"]
    @film.update!(bitrate: nil)
    assert playback_info(@film)["TranscodingUrl"], "it may be bigger"
  end

  test "a file that can't be converted is an error, not an empty download" do
    Dir.mktmpdir do |folder|
      stub_const(Canister, :TRANSCODE_DIRECTORY, folder) do
        get "/jellyfin#{playback_info(@film)["TranscodingUrl"]}"
        assert_response :internal_server_error
      end
    end
  end

  test "a library that can't be copied from can't be downloaded from" do
    Library::LocalBackend.define_method(:copyable?) { false }
    api(:get, "Items/#{guid(@film)}/Download")
    assert_response :forbidden
    assert_nil playback_info(@film)["TranscodingUrl"]
    api(:get, "Videos/#{guid(@film)}/converted.mp4", bitrate: 1_000_000)
    assert_response :forbidden
  ensure
    Library::LocalBackend.remove_method(:copyable?)
  end

  test "a bucket's own address is only for players that send no header" do
    bucket = Library.create!(name: "Bucket", kind: "s3", path: "s3://films", username: "key", password: "secret", direct_links: true, reachability: "reachable", reachability_checked_at: Time.current)
    video = Video.create!(title: "Remote", path: "remote.mkv", library: bucket)
    get "/jellyfin/Videos/#{guid(video)}/stream", params: {ApiKey: @token}
    assert_match(/X-Amz-Signature/, response.location)

    stub_request(:head, /remote\.mkv/).to_return(headers: {"Content-Length" => "4", "ETag" => '"v1"'})
    stub_request(:get, /remote\.mkv/).to_return(body: "film", headers: {"Content-Length" => "4"})
    get "/jellyfin/Videos/#{guid(video)}/stream", params: {ApiKey: @token}, headers: {"Authorization" => 'MediaBrowser Token=""'}
    assert_equal [200, "film"], [response.status, response.body]
    api(:get, "Items/#{guid(video)}/Download")
    assert_equal [200, "film"], [response.status, response.body]
  end

  test "what was watched offline is sent later" do
    send_later = ->(**data) { api(:post, "UserItems/#{guid(@film)}/UserData", userId: guid(@user), body: data) }
    watched = 2.days.ago.change(usec: 0)
    data = send_later.call(Played: false, PlaybackPositionTicks: 600 * 10_000_000, PlayedPercentage: 8.5, LastPlayedDate: watched.iso8601(3))
    assert_equal [6_000_000_000, watched], [data["PlaybackPositionTicks"], Time.zone.parse(data["LastPlayedDate"])]

    send_later.call(Played: true, PlaybackPositionTicks: 0, PlayedPercentage: 0, LastPlayedDate: 1.day.ago.iso8601(3))
    watch = @user.watches.sole
    assert_equal [1, nil], [watch.play_count, watch.resume_at]
    assert_in_delta 1.day.ago, watch.last_watched_at, 5

    send_later.call(Played: false, PlaybackPositionTicks: 0, LastPlayedDate: Time.current.iso8601(3))
    assert_empty @user.watches
  end

  def capture_queries(&block)
    count = 0
    ActiveSupport::Notifications.subscribed(->(*) { count += 1 }, "sql.active_record", &block)
    count
  end
end
