require "test_helper"
require "support/show_test_helper"

# Each request here is one that Rivulet 1.4 makes, with the parameters it sends.
class JellyfinApi::RivuletTest < ActionDispatch::IntegrationTest
  include ShowTestHelper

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

  test "extras stay out of the films" do
    trailer = film("Alien Trailer", path: "Alien-trailer.mkv")
    assert trailer.kind_extra?
    assert_equal ["Alien"], titles(parentId: guid(@library), recursive: true, includeItemTypes: "Movie,Series")
    assert_equal ["Alien Trailer"], titles(ids: guid(trailer))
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

  # What Rivulet asks a library for, by the type it was given
  def grid(type, **params) = titles(parentId: guid(@library), recursive: true, includeItemTypes: type, sortBy: "SortName", sortOrder: "Ascending", fields: FIELDS, **params)

  def show_with(seasons, title: "Lost", **attributes)
    create_show(title, {}, **attributes).tap do |show|
      seasons.each { |number, count| (1..count).each { |episode| create_episode(show, number, episode, library: @library) } }
    end
  end

  def episodes(show, **params) = api(:get, "Shows/#{guid(show)}/Episodes", params: {fields: FIELDS, **params})["Items"]

  test "a library opens as films, shows, or both" do
    type = -> { api(:get, "UserViews")["Items"].sole["CollectionType"] }
    show_with({1 => 1})
    assert_nil type.call
    assert_equal ["Alien"], grid("Movie")
    assert_equal ["Lost"], grid("Series")
    assert_equal ["Alien", "Lost"], grid("Movie,Series,Video,MusicVideo")
    # It browses those as folders
    assert_equal ["Lost", "Alien"], titles(parentId: guid(@library), sortBy: "IsFolder,SortName", sortOrder: "Descending,Ascending", startIndex: 0, limit: 50)
    @film.destroy!
    assert_equal "tvshows", type.call
  end

  test "a few films among the shows don't turn a library into folders" do
    type = -> { api(:get, "UserViews")["Items"].sole["CollectionType"] }
    show_with({1 => 3})
    assert_nil type.call, "it's called Films, but is mostly episodes"
    @library.update!(name: "TV Shows (Den)")
    assert_equal "tvshows", type.call
    assert_equal ["Lost"], grid("Series")
    assert_equal ["Alien"], titles(searchTerm: "alien", recursive: true, includeItemTypes: "Movie,Series,Episode")

    @library.update!(name: "Den")
    assert_nil type.call, "nothing says what it's for"
    @library.update!(default_video_kind: "tv")
    assert_equal "tvshows", type.call

    @library.update!(default_video_kind: "movie")
    %w[Brazil Casablanca Dune].each { |title| film(title) }
    assert_equal "movies", type.call
    assert_equal ["Lost"], titles(searchTerm: "lost", recursive: true, includeItemTypes: "Movie,Series,Episode")
  end

  test "a show has seasons, and those have episodes" do
    show = show_with({0 => 1, 1 => 2, 2 => 1}, date: "2004-09-22", rating: 90, details: "A plane crashes.", tvdb_id: "73739")
    show.add_tag("Drama")
    item = api(:get, "Items", params: {includeItemTypes: "Series", recursive: true, fields: FIELDS})["Items"].sole
    assert_equal ["Series", "Lost", true, 2004, 9.0, 4, 3, ["Drama"], {"Tvdb" => "73739"}],
      item.values_at("Type", "Name", "IsFolder", "ProductionYear", "CommunityRating", "RecursiveItemCount", "ChildCount", "Genres", "ProviderIds")
    assert_equal [4, false], item["UserData"].values_at("UnplayedItemCount", "Played")
    assert_equal "Series", api(:get, "Items/#{guid(show)}")["Type"]

    seasons = api(:get, "Shows/#{guid(show)}/Seasons", params: {fields: FIELDS})["Items"]
    assert_equal [["Season 1", 1, 2], ["Season 2", 2, 1], ["Specials", 0, 1]], seasons.map { |season| season.values_at("Name", "IndexNumber", "RecursiveItemCount") }
    assert_equal [guid(show)], seasons.map { |season| season["SeriesId"] }.uniq
    assert_equal guid(show), api(:get, "Items/#{seasons.first["Id"]}")["SeriesId"]

    first = episodes(show, seasonId: seasons.first["Id"])
    assert_equal [["Episode", "Lost 1x1", "Lost", 1, 1], ["Episode", "Lost 1x2", "Lost", 1, 2]],
      first.map { |episode| episode.values_at("Type", "Name", "SeriesName", "ParentIndexNumber", "IndexNumber") }
    assert_equal [seasons.first["Id"], guid(show)], first.first.values_at("SeasonId", "SeriesId")
    assert_equal ["Lost 1x1", "Lost 1x2", "Lost 2x1", "Lost 0x1"], episodes(show).map { |episode| episode["Name"] }

    # The same, a folder at a time
    assert_equal ["Season 1", "Season 2"], titles(parentId: guid(show), sortBy: "IsFolder,SortName").last(2)
    assert_equal ["Lost 1x1", "Lost 1x2"], titles(parentId: seasons.first["Id"])
    api(:get, "Shows/#{"0" * 32}/Seasons")
    assert_response :not_found
  end

  test "filters shows by what they say or what's in them" do
    lost = show_with({1 => 2}, date: "2004-09-22", rating: 50)
    dark = show_with({1 => 1}, title: "Dark", date: "2017-12-01", rating: 90)
    lost.add_tag("Drama")
    lost.episodes.first.people << people(:person)
    @user.watch_of(dark.episodes.first).mark_finished

    assert_equal %w[Dark Lost], grid("Series")
    assert_equal %w[Dark Lost], grid("Series", sortBy: "CommunityRating,SortName", sortOrder: "Descending")
    assert_equal %w[Dark Lost], grid("Series", sortBy: "DateLastContentAdded,SortName", sortOrder: "Descending")
    assert_equal ["Lost"], grid("Series", nameStartsWith: "L")
    assert_equal ["Lost"], grid("Series", years: "2004,2005")
    assert_equal ["Lost"], grid("Series", filters: "IsUnplayed")
    assert_equal ["Dark"], grid("Series", filters: "IsPlayed")
    genre = api(:get, "Genres", params: {parentId: guid(@library), includeItemTypes: "Series"})["Items"].sole
    assert_equal ["Lost"], grid("Series", genreIds: genre["Id"])
    assert_equal [2004, 2017], api(:get, "Items/Filters", params: {parentId: guid(@library), includeItemTypes: "Series"})["Years"]
    assert_equal ["Lost"], titles(personIds: guid(people(:person)), includeItemTypes: "Movie,Series", recursive: true)
    assert_equal ["Dark 1x1"], titles(includeItemTypes: "Episode", recursive: true, filters: "IsPlayed", sortBy: "DatePlayed", sortOrder: "Descending")
    assert_equal ["Lost"], titles(ids: guid(lost), fields: "ProviderIds")

    page = api(:get, "Items", params: {parentId: guid(@library), recursive: true, includeItemTypes: "Movie,Series", sortBy: "SortName", startIndex: 1, limit: 1})
    assert_equal [["Dark"], 3], [page["Items"].map { |item| item["Name"] }, page["TotalRecordCount"]]
  end

  test "searching for a show finds it without each of its episodes" do
    show_with({1 => 1}).episodes.sole.update!(title: "Tabula Rasa", path: "Lost/Tabula Rasa.mkv")
    search = ->(words) { titles(searchTerm: words, recursive: true, includeItemTypes: "Movie,Series,Episode,MusicVideo", limit: 50) }
    assert_equal ["Lost"], search.call("lost")
    assert_equal ["Tabula Rasa"], search.call("tabula")
  end

  test "similar shows, and similar films, share tags" do
    lost, dark = show_with({1 => 1}), show_with({1 => 1}, title: "Dark")
    [lost, dark, @film, film("Aliens")].each { |record| record.add_tag("Eerie") }
    similar = ->(record) { api(:get, "Items/#{guid(record)}/Similar")["Items"].map { |item| item["Name"] } }
    assert_equal ["Dark"], similar.call(lost)
    assert_equal ["Dark"], similar.call(lost.episodes.first)
    assert_equal ["Aliens"], similar.call(@film)
  end

  test "carries on with a show from Resume, then Next Up" do
    show = show_with({0 => 1, 1 => 2, 2 => 1})
    first, second = show.seasons.find_by(number: 1).episodes.order(:episode_number).to_a
    resume = -> { api(:get, "UserItems/Resume", params: {limit: 24, mediaTypes: "Video", parentId: guid(@library)})["Items"].map { |item| item["Name"] } }
    next_up = ->(**params) { api(:get, "Shows/NextUp", params: params)["Items"].map { |item| item["Name"] } }
    home = {limit: 24, enableResumable: false, fields: FIELDS}

    assert_empty next_up.call(**home)
    assert_equal ["Lost 1x1"], next_up.call(seriesId: guid(show), limit: 1), "a show that hasn't been started begins at the beginning"

    @user.watch_of(first).reached(500)
    assert_equal [["Lost 1x1"], []], [resume.call, next_up.call(**home)]
    assert_equal ["Lost 1x1"], next_up.call(seriesId: guid(show), limit: 1)

    @user.watch_of(first).reached(990)
    assert_equal [[], ["Lost 1x2"]], [resume.call, next_up.call(**home, parentId: guid(@library))]
    assert_empty next_up.call(**home, parentId: guid(Library.create!(name: "Other", path: "/other")))

    @user.watch_of(second).mark_finished
    assert_equal ["Lost 2x1"], next_up.call(**home)
    api(:post, "UserPlayedItems/#{guid(show)}")
    assert_empty next_up.call(**home)
  end

  test "newly added episodes appear as their show" do
    show_with({1 => 3})
    film("Brazil").update_columns(created_at: 1.day.ago)
    latest = ->(**params) { api(:get, "Items/Latest", params: {parentId: guid(@library), limit: 24, **params}).map { |item| item["Name"] } }
    assert_equal ["Lost", "Alien", "Brazil"], latest.call
    assert_equal ["Lost", "Alien", "Brazil"], latest.call(includeItemTypes: "Movie,Episode,Video,MusicVideo")
  end

  test "marks and rates a show and a season" do
    show = show_with({1 => 2, 2 => 1})
    season = show.seasons.find_by(number: 1)
    data = api(:post, "UserPlayedItems/#{guid(season)}")
    assert_equal [true, 0], data.values_at("Played", "UnplayedItemCount")
    assert_equal [false, 1], api(:get, "Items/#{guid(show)}")["UserData"].values_at("Played", "UnplayedItemCount")
    assert_equal true, api(:post, "UserPlayedItems/#{guid(show)}")["Played"]
    assert_equal 3, api(:delete, "UserPlayedItems/#{guid(show)}")["UnplayedItemCount"]
    assert_empty Watch.all
    api(:post, "UserItems/#{guid(show)}/UserData", params: {Rating: 8}, as: :json)
    assert_equal 80, show.reload.rating
  end

  test "versions of an episode are one, with a choice of file" do
    show = show_with({1 => 1})
    small = show.episodes.sole
    small.update!(height: 720)
    large = film("Lost 1x1", path: "large.mkv", season: small.season, episode_number: 1, height: 2160, duration: 1000)
    File.binwrite(File.join(@dir, small.path), "small")

    item = episodes(show).sole
    assert_equal [guid(large), 2], item.values_at("Id", "MediaSourceCount")
    assert_equal 1, api(:get, "Items/#{guid(show)}")["RecursiveItemCount"]
    assert_equal [guid(large), guid(small)], api(:get, "Items/#{guid(large)}")["MediaSources"].map { |source| source["Id"] }
    assert_equal 2, api(:post, "Items/#{guid(large)}/PlaybackInfo", params: {}, as: :json)["MediaSources"].size

    get "/jellyfin/Videos/#{guid(large)}/stream", params: {mediaSourceId: guid(small), ApiKey: @token}
    assert_equal "small", response.body
    get "/jellyfin/Videos/#{guid(large)}/stream", params: {mediaSourceId: guid(@film), ApiKey: @token}
    assert_equal "0123456789", response.body, "only its own versions"

    api(:post, "Sessions/Playing/Stopped", params: {ItemId: guid(large), MediaSourceId: guid(small), PositionTicks: 500 * 10_000_000}, as: :json)
    assert_equal small, @user.watches.sole.video
    assert_equal [guid(small), 5_000_000_000], episodes(show).sole.then { |episode| [episode["Id"], episode["UserData"]["PlaybackPositionTicks"]] }
  end

  test "a show's pictures are its own, or else its newest episode's" do
    show = show_with({1 => 1})
    show.episodes.sole.screenshots.create!(timecode: 1).image.attach(io: StringIO.new("still"), filename: "a.jpg", content_type: "image/jpeg")
    load = lambda do
      item = api(:get, "Items", params: {includeItemTypes: "Series", recursive: true})["Items"].sole
      {"Primary" => item["ImageTags"]["Primary"], "Backdrop/0" => item["BackdropImageTags"].sole}.map do |type, tag|
        get "/jellyfin/Items/#{item["Id"]}/Images/#{type}", params: {tag: tag}
        response.body
      end
    end
    assert_equal %w[still still], load.call

    show.poster.attach(io: StringIO.new("poster"), filename: "p.jpg", content_type: "image/jpeg")
    show.backdrop.attach(io: StringIO.new("backdrop"), filename: "b.jpg", content_type: "image/jpeg")
    assert_equal %w[poster backdrop], load.call

    episode = episodes(show).sole
    get "/jellyfin/Items/#{episode["ParentBackdropItemId"]}/Images/Backdrop", params: {tag: episode["ParentBackdropImageTags"].sole}
    assert_equal "backdrop", response.body
    get "/jellyfin/Items/#{episode["SeriesId"]}/Images/Primary", params: {tag: episode["SeriesPrimaryImageTag"]}
    assert_equal "poster", response.body
  end

  test "a hundred episodes take the same few queries as one" do
    show = show_with({1 => 1})
    asks = [-> { episodes(show) }, -> { grid("Series") }, -> { grid("Episode") }]
    asks.each(&:call)
    few = asks.map { |ask| capture_queries(&ask) }
    (2..12).each { |number| create_episode(show, 1, number, library: @library) }
    show_with({1 => 3}, title: "Dark")
    asks.zip(few) { |ask, before| assert_operator capture_queries(&ask), :<=, before + 2 }
  end

  test "finds videos and people" do
    film("Brazil")
    person = people(:person)
    person.update!(name: "Sigourney Weaver", alias_names: "Susan Weaver")
    @film.people << person
    assert_equal ["Alien"], titles(searchTerm: "ali", recursive: true, includeItemTypes: "Movie,Series,Episode,MusicVideo", limit: 50, fields: FIELDS)

    found = api(:get, "Persons", params: {searchTerm: "weaver", limit: 50})["Items"].sole
    assert_equal ["Alien"], titles(personIds: found["Id"], includeItemTypes: "Movie,Series", recursive: true, sortBy: "ProductionYear,SortName", sortOrder: "Descending,Ascending")
    assert_equal "Sigourney Weaver", api(:get, "Items/#{found["Id"]}")["Name"]
    assert_equal [found], api(:get, "Persons", params: {searchTerm: "susan", limit: 50})["Items"]
  end

  test "shows a video with its people and markers" do
    @film.people << people(:person)
    @film.video_markers.create!(seconds: 90.5, title: "The egg")
    item = api(:get, "Items/#{guid(@film)}")

    assert_equal [["Person", "Actor", ""]], item["People"].map { |person| person.values_at("Name", "Type", "Role") }
    assert_equal [{"Name" => "The egg", "StartPositionTicks" => 905_000_000}], item["Chapters"]
    source = item["MediaSources"].sole
    assert_equal ["mkv", true, %w[hevc eac3]], [source["Container"], source["SupportsDirectPlay"], source["MediaStreams"].map { |stream| stream["Codec"] }]
    api(:get, "Items/#{"0" * 32}")
    assert_response :not_found
  end

  test "says what people did in a video" do
    Contribution.set_kinds(%w[actor director musician], person: people(:person), video: @film)

    assert_equal [["Director", ""], ["Actor", "Musician"]],
      api(:get, "Items/#{guid(@film)}")["People"].map { |person| person.values_at("Type", "Role") }
  end

  test "suggests the videos with the most tags in common" do
    close, far, _none = film("Aliens"), film("Brazil"), film("Casablanca")
    [@film, close, far].each { |video| video.add_tag("Film") }
    [@film, close].each { |video| video.add_tag("Horror") }
    assert_equal %w[Aliens Brazil], api(:get, "Items/#{guid(@film)}/Similar", params: {limit: 20, fields: FIELDS})["Items"].map { |item| item["Name"] }
  end

  test "a film that TMDB knows has its poster, backdrop and description" do
    movie = Movie.create!(tmdb_id: "348", title: "Alien", details: "In space.", certificate: "R", date: "1979-05-25", fetched_at: Time.current)
    %w[poster backdrop].each { |name| movie.public_send(name).attach(io: StringIO.new(name), filename: "#{name}.jpg", content_type: "image/jpeg") }
    @film.match_movie(movie)

    item = api(:get, "Items", params: {fields: FIELDS})["Items"].sole
    assert_equal ["In space.", "R", "348"], [item["Overview"], item["OfficialRating"], item["ProviderIds"]["Tmdb"]]
    {"Primary" => item["ImageTags"]["Primary"], "Backdrop" => item["BackdropImageTags"].sole}.zip(%w[poster backdrop]) do |(type, tag), picture|
      get "/jellyfin/Items/#{item["Id"]}/Images/#{type}", params: {tag: tag}
      assert_equal picture, response.body
    end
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
