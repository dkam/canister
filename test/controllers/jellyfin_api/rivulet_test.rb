require "test_helper"

# Each request here is one that Rivulet 1.4 makes, with the parameters it sends.
class JellyfinApi::RivuletTest < ActionDispatch::IntegrationTest
  HEADER = 'MediaBrowser Client="Rivulet", Device="Living Room", DeviceId="abc", Version="1.4.0"'
  FIELDS = "Overview,RecursiveItemCount,SortName,ParentId,MediaSourceCount,Genres,ProviderIds"

  setup do
    @user = User.sole
    @dir = Dir.mktmpdir("films", Rails.root.join("tmp"))
    @library = Library.create!(name: "Films", path: Pathname(@dir).relative_path_from(Rails.root).to_s)
    Library.where.not(id: @library.id).delete_all
    videos(:video).destroy!
    @film = film("Alien", duration: 7000, rating: 85, date: "1979-05-25", video_codec: "hevc", audio_codec: "eac3", width: 3840, height: 2160)
    @token = device_token
  end

  teardown { FileUtils.rm_rf(@dir) }

  def film(title, path: "#{title}.mkv", library: @library, **attributes)
    File.binwrite(File.join(@dir, path), "0123456789") if library == @library
    Video.create!(title: title, path: path, library: library, **attributes)
  end

  def device_token(user = @user)
    user.devices.new(name: "Living Room", app: "Rivulet").connect!
  end

  def guid(record) = JellyfinApi::Guid.from_id(record.id)

  def api(verb, path, token: @token, **options)
    sign_out_browser
    headers = {"Authorization" => token ? %(#{HEADER}, Token="#{token}") : HEADER}.merge(options.delete(:headers) || {})
    process(verb, "/jellyfin/#{path}", headers: headers, **options)
    response.parsed_body if response.body.present?
  end

  def titles(**params) = api(:get, "Items", params: params)["Items"].map { |item| item["Name"] }

  test "signs in with a code that is typed into Canister" do
    info = api(:get, "System/Info/Public", token: nil)
    assert_equal "Jellyfin Server", info["ProductName"]
    assert_match(/\A\h{32}\z/, info["Id"])

    started = api(:post, "QuickConnect/Initiate", token: nil)
    assert_match(/\A\d{6}\z/, started["Code"])
    poll = -> { api(:get, "QuickConnect/Connect", token: nil, params: {secret: started["Secret"]})["Authenticated"] }
    assert_equal false, poll.call
    api(:post, "Users/AuthenticateWithQuickConnect", token: nil, params: {Secret: started["Secret"]}, as: :json)
    assert_response :unauthorized

    sign_in_browser
    code = started["Code"].insert(3, " ")
    post settings_devices_path, params: {code: code}
    assert_redirected_to settings_devices_path
    assert_equal "Rivulet on Living Room is connected.", flash[:notice]
    assert_equal true, poll.call

    result = api(:post, "Users/AuthenticateWithQuickConnect", token: nil, params: {Secret: started["Secret"]}, as: :json)
    assert_equal guid(@user), result["User"]["Id"]
    assert_equal "Dan", api(:get, "Users/Me", token: result["AccessToken"])["Name"]

    api(:post, "Users/AuthenticateWithQuickConnect", token: nil, params: {Secret: started["Secret"]}, as: :json)
    assert_response :unauthorized, "a secret works once"
    api(:post, "Sessions/Logout", token: result["AccessToken"])
    api(:get, "Users/Me", token: result["AccessToken"])
    assert_response :unauthorized
  end

  test "a code lapses" do
    started = api(:post, "QuickConnect/Initiate", token: nil)
    travel 11.minutes
    api(:get, "QuickConnect/Connect", token: nil, params: {secret: started["Secret"]})
    assert_response :not_found
    assert_nil Device.approve(started["Code"], user: @user)
  end

  test "signs in with a password, for those who have one" do
    user = User.create!(username: "sam", password: "correct horse")
    result = api(:post, "Users/AuthenticateByName", token: nil, params: {Username: "sam", Pw: "correct horse"}, as: :json)
    assert_equal user, Device.authenticate(result["AccessToken"]).user

    ["wrong", nil, ""].each do |password|
      api(:post, "Users/AuthenticateByName", token: nil, params: {Username: "sam", Pw: password}, as: :json)
      assert_response :unauthorized
    end
  end

  test "a browser's sign-in doesn't work here" do
    sign_in_browser
    get "/jellyfin/UserViews"
    assert_response :unauthorized
  end

  test "shows the libraries that hold videos" do
    Library.create!(name: "Empty", path: "/empty")
    Library.create!(name: "Going", path: "/going", status: "deleting")
    assert_equal [["Films", "movies", guid(@library)]],
      api(:get, "UserViews")["Items"].map { |view| view.values_at("Name", "CollectionType", "Id") }
  end

  test "lists a library a page at a time" do
    @film.add_tag("Horror")
    film("brazil")
    untitled = film(nil, path: "Casablanca.mkv")
    grid = {parentId: guid(@library), recursive: true, includeItemTypes: "Movie", sortBy: "SortName", sortOrder: "Ascending",
            limit: 2, enableTotalRecordCount: true, fields: FIELDS}

    page = api(:get, "Items", params: grid.merge(startIndex: 0))
    assert_equal ["Alien", "brazil"], page["Items"].map { |item| item["Name"] }
    assert_equal 3, page["TotalRecordCount"]
    assert_equal ["Casablanca"], titles(**grid, startIndex: 2)

    alien = page["Items"].first
    assert_equal ["Movie", 1979, 8.5, 70_000_000_000, ["Horror"], guid(@library)],
      alien.values_at("Type", "ProductionYear", "CommunityRating", "RunTimeTicks", "Genres", "ParentId")
    assert_equal "1979-05-25T00:00:00.0000000Z", alien["PremiereDate"]
    assert_match(/T\d\d:\d\d:\d\d\.\d{7}Z\z/, alien["DateCreated"])

    counts = {A: 1, B: 1, C: 1, D: 0}.map { |letter, _| [letter, api(:get, "Items", params: grid.merge(limit: 0, nameStartsWith: letter))["TotalRecordCount"]] }.to_h
    assert_equal({A: 1, B: 1, C: 1, D: 0}, counts)
    assert_equal [], titles(**grid, nameLessThan: "A")

    horror = api(:get, "Genres", params: {parentId: guid(@library), includeItemTypes: "Movie"})["Items"].sole
    assert_equal ["Alien"], titles(**grid, genreIds: horror["Id"])
    assert_equal [1979], api(:get, "Items/Filters", params: {parentId: guid(@library), includeItemTypes: "Movie"})["Years"]
    assert_equal ["Alien"], titles(**grid, years: (1970..1979).to_a.join(","))

    assert_equal ["Casablanca", "Alien"], titles(ids: [untitled, @film].map { |video| guid(video) }.join(","), sortBy: "SortName", sortOrder: "Descending")
    ["Series", "BoxSet", "Playlist"].each { |type| assert_empty titles(includeItemTypes: type, recursive: true) }
    assert_empty titles(parentId: guid(Library.create!(name: "Other", path: "/other")))
    assert_empty titles(parentId: "nonsense")
  end

  test "sorts in every way that Rivulet offers" do
    film("Brazil", rating: 90, date: "1985-01-01").update_columns(created_at: 1.day.ago)
    {"SortName" => %w[Alien Brazil], "PremiereDate,SortName" => %w[Alien Brazil], "DateCreated,SortName" => %w[Brazil Alien],
     "CommunityRating,SortName" => %w[Alien Brazil], "DateLastContentAdded,SortName" => %w[Brazil Alien]}.each do |sort, expected|
      assert_equal expected, titles(sortBy: sort, sortOrder: "Ascending"), sort
      assert_equal expected.reverse, titles(sortBy: sort, sortOrder: "Descending"), sort
    end
    assert_equal 2, titles(sortBy: "Random", limit: 5).size

    @user.watch_of(@film).reached(100)
    assert_equal %w[Alien Brazil], titles(sortBy: "DatePlayed", sortOrder: "Descending")
  end

  test "an episode is a film that's named after its show" do
    season = Show.create!(title: "Lost").seasons.create!(number: 1)
    film("Pilot", season: season, episode_number: 2)
    assert_equal ["Alien", "Lost - S01E02 - Pilot"], titles(sortBy: "SortName")
    assert_equal ["Lost - S01E02 - Pilot"], titles(nameStartsWith: "L")
    film("Unaired", season: season)
    assert_equal ["Lost - S01E02 - Pilot", "Lost - Unaired"], titles(nameStartsWith: "L")
  end

  test "finds videos and people" do
    film("Brazil")
    person = people(:person)
    person.update_columns(name: "Sigourney Weaver")
    @film.people << person
    assert_equal ["Alien"], titles(searchTerm: "ali", recursive: true, includeItemTypes: "Movie,Series,Episode,MusicVideo", limit: 50, fields: FIELDS)

    found = api(:get, "Persons", params: {searchTerm: "weaver", limit: 50})["Items"].sole
    assert_equal ["Alien"], titles(personIds: found["Id"], includeItemTypes: "Movie,Series", recursive: true, sortBy: "ProductionYear,SortName", sortOrder: "Descending,Ascending")
    assert_equal "Sigourney Weaver", api(:get, "Items/#{found["Id"]}")["Name"]
  end

  test "shows a video with its people and markers" do
    @film.people << people(:person)
    @film.video_markers.create!(seconds: 90.5, title: "The egg")
    item = api(:get, "Items/#{guid(@film)}")

    assert_equal ["Person"], item["People"].map { |person| person["Name"] }
    assert_equal [{"Name" => "The egg", "StartPositionTicks" => 905_000_000}], item["Chapters"]
    source = item["MediaSources"].sole
    assert_equal ["mkv", true, %w[hevc eac3]], [source["Container"], source["SupportsDirectPlay"], source["MediaStreams"].map { |stream| stream["Codec"] }]
    api(:get, "Items/#{"0" * 32}")
    assert_response :not_found
  end

  test "suggests the videos with the most tags in common" do
    close, far, _none = film("Aliens"), film("Brazil"), film("Casablanca")
    [@film, close, far].each { |video| video.add_tag("Film") }
    [@film, close].each { |video| video.add_tag("Horror") }
    assert_equal %w[Aliens Brazil], api(:get, "Items/#{guid(@film)}/Similar", params: {limit: 20, fields: FIELDS})["Items"].map { |item| item["Name"] }
  end

  test "pictures need the address Canister gave out, and nothing else" do
    @film.screenshots.create!(timecode: 1).image.attach(io: StringIO.new("jpeg"), filename: "a.jpg", content_type: "image/jpeg")
    item = api(:get, "Items", params: {fields: FIELDS})["Items"].sole
    tag = item["ImageTags"]["Primary"]
    assert_equal [tag], item["BackdropImageTags"]

    get "/jellyfin/Items/#{item["Id"]}/Images/Primary", params: {tag: tag, fillWidth: 400, fillHeight: 600}
    assert_equal ["jpeg", "image/jpeg"], [response.body, response.media_type]

    other = film("Brazil")
    other.screenshots.create!(timecode: 1).image.attach(io: StringIO.new("other"), filename: "b.jpg", content_type: "image/jpeg")
    [[@film, nil], [@film, "0" * 32], [other, tag]].each do |video, wrong|
      get "/jellyfin/Items/#{guid(video)}/Images/Primary", params: {tag: wrong}
      assert_response :not_found
    end
  end

  test "plays the original file, with the token in the address" do
    info = api(:post, "Items/#{guid(@film)}/PlaybackInfo", params: {UserId: guid(@user), MaxStreamingBitrate: 400_000_000, DeviceProfile: {DirectPlayProfiles: [{Type: "Video"}]}}, as: :json)
    source = info["MediaSources"].sole
    address = "/jellyfin/Videos/#{guid(@film)}/stream"
    params = {static: true, mediaSourceId: source["Id"], playSessionId: info["PlaySessionId"], ApiKey: @token}

    get address, params: params, headers: {"Range" => "bytes=2-5"}
    assert_equal ["2345", "bytes 2-5/10", "video/x-matroska"], [response.body, response.headers["Content-Range"], response.media_type]
    get address, params: params, headers: {"Range" => "bytes=-3"}
    assert_equal "789", response.body
    get address, params: params.merge(ApiKey: "wrong")
    assert_response :unauthorized

    api(:get, "Items/#{guid(@film)}/Download")
    assert_equal "0123456789", response.body
  end

  test "sends all of a long range, and the original rather than the converted copy" do
    size = Videos::DirectStreamsController::MAX_RANGE_BYTES + 100
    File.binwrite(File.join(@dir, @film.path), "x" * size)
    FileUtils.mkdir_p(Canister::TRANSCODE_DIRECTORY)
    File.binwrite(@film.transcode_path, "converted")
    get "/jellyfin/Videos/#{guid(@film)}/stream", params: {ApiKey: @token}, headers: {"Range" => "bytes=0-"}
    assert_equal size, response.body.bytesize
  ensure
    FileUtils.rm_f(@film.transcode_path)
  end

  test "keeps the same place as the website" do
    report = ->(path, seconds) { api(:post, path, params: {ItemId: guid(@film), PositionTicks: seconds * 10_000_000, IsPaused: false, CanSeek: true, PlayMethod: "DirectPlay"}, as: :json) }
    resuming = -> { api(:get, "UserItems/Resume", params: {limit: 24, mediaTypes: "Video", parentId: guid(@library), fields: FIELDS})["Items"].map { |item| [item["Name"], item["UserData"]["PlaybackPositionTicks"]] } }

    report.call("Sessions/Playing", 0)
    assert_empty Watch.all
    report.call("Sessions/Playing/Progress", 600)
    report.call("Sessions/Playing/Stopped", 700)
    assert_response :no_content
    assert_equal 700, @user.watches.sole.resume_at
    assert_equal [["Alien", 7_000_000_000]], resuming.call

    report.call("Sessions/Playing", 0)
    assert_equal 700, @user.watches.sole.resume_at, "starting again doesn't lose the place"

    assert_equal ["Alien"], api(:get, "Items/Latest", params: {parentId: guid(@library), limit: 24}).map { |item| item["Name"] }
    report.call("Sessions/Playing/Stopped", 6900)
    assert_empty resuming.call
    assert_empty api(:get, "Items/Latest", params: {parentId: guid(@library), limit: 24})
    assert_empty titles(filters: "IsUnplayed")
    played = api(:get, "Items", params: {filters: "IsPlayed"})["Items"].sole["UserData"]
    assert_equal [true, 1, 0], played.values_at("Played", "PlayCount", "PlaybackPositionTicks")
  end

  test "marks as watched and back, and rates" do
    assert_equal true, api(:post, "UserPlayedItems/#{guid(@film)}")["Played"]
    assert_equal false, api(:delete, "UserPlayedItems/#{guid(@film)}")["Played"]
    assert_empty Watch.all

    api(:post, "UserItems/#{guid(@film)}/UserData", params: {Rating: 7}, as: :json)
    assert_equal 70, @film.reload.rating
    api(:post, "UserItems/#{guid(@film)}/UserData", params: {PlaybackPositionTicks: 500_0000000}, as: :json)
    assert_equal 500, @user.watches.sole.resume_at
  end

  test "each device sees its own user's place" do
    @user.watch_of(@film).reached(700)
    sam = device_token(User.create!(issuer: "https://auth.example.com", subject: "sam"))
    assert_empty api(:get, "UserItems/Resume", token: sam)["Items"]
    assert_equal 0, api(:get, "Items/#{guid(@film)}", token: sam)["UserData"]["PlaybackPositionTicks"]
  end

  test "a whole library takes the same few queries however big it is" do
    ask = -> { api(:get, "Items", params: {parentId: guid(@library), recursive: true, includeItemTypes: "Movie,Series", fields: FIELDS}) }
    ask.call
    few = capture_queries { ask.call }
    5.times { |i| film("Film #{i}").add_tag("Tag") }
    ask.call
    many = capture_queries { ask.call }
    # Tags are loaded only once there are some
    assert_operator many, :<=, few + 2
  end

  def capture_queries(&block)
    count = 0
    ActiveSupport::Notifications.subscribed(->(*) { count += 1 }, "sql.active_record", &block)
    count
  end
end
