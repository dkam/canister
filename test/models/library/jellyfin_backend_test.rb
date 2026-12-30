require "test_helper"
require "support/jellyfin_test_helper"

class Library::JellyfinBackendTest < ActiveSupport::TestCase
  include JellyfinTestHelper
  include ActiveJob::TestHelper

  PATH = "media/Heat (1995)/Heat.mp4"
  BYTES = Random.new(1).bytes(200_000)

  setup do
    @server = signed_in_server
    @library = @server.add_library(VIEW_ID, "Movies")
  end

  test "lists every version of every film, page by page" do
    two = jellyfin_film(name: "Alien", id: "a" * 32, MediaSources: [
      jellyfin_source(id: "a" * 32, path: "/media/Alien/1080p.mkv", Name: "1080p"),
      jellyfin_source(id: "b" * 32, path: "/media/Alien/720p.mkv", Name: "720p")
    ])
    filler = Array.new(Jellyfin::Client::PAGE_SIZE - 1) { |n| jellyfin_film(id: format("%032x", n), path: "/media/#{n}.txt") }
    stub_items([jellyfin_film, *filler])
    stub_items([two], start: Jellyfin::Client::PAGE_SIZE)

    assert_equal [PATH, "media/Alien/1080p.mkv", "media/Alien/720p.mkv"], backend.list_files(extensions: %w[mp4 mkv])
    assert_equal "b" * 32, backend.external_id("media/Alien/720p.mkv")
    assert_equal "Alien (720p)", backend.details("media/Alien/720p.mkv")[:title]
  end

  test "leaves out discs, links to elsewhere and ids that aren't" do
    stub_items([jellyfin_film(MediaSources: [
      jellyfin_source(path: "/media/a.mp4", VideoType: "Dvd"),
      jellyfin_source(path: "/media/b.mp4", IsRemote: true),
      jellyfin_source(path: "http://elsewhere.test/c.mp4", Protocol: "Http"),
      jellyfin_source(path: "/media/d.mp4", id: "$(touch x)")
    ])])
    assert_empty backend.list_files(extensions: %w[mp4])
  end

  test "names a file itself when the server doesn't say where it is" do
    stub_items([jellyfin_film(MediaSources: [jellyfin_source(path: nil)])])
    assert_equal ["Heat [#{FILE_ID}].mp4"], backend.list_files(extensions: %w[mp4])
  end

  test "reads a Windows server's paths" do
    stub_items([jellyfin_film(path: 'D:\Films\Heat.mp4')])
    assert_equal ["D:/Films/Heat.mp4"], backend.list_files(extensions: %w[mp4])
  end

  test "a scan takes the details from the server and leaves out what reads the whole film" do
    stub_items([jellyfin_film(Overview: "A heist.", PremiereDate: "1995-12-15T00:00:00.0000000Z")])
    stub_jellyfin_file(BYTES)
    ScanService.run(library_id: @library.id)

    video = Video.find_by!(path: PATH)
    assert_equal ["Heat", "A heist.", Date.new(1995, 12, 15), 40, "h264", "aac", 1920, 1080],
      video.values_at(:title, :details, :date, :duration, :video_codec, :audio_codec, :width, :height)
    assert_equal [FILE_ID, 200_000], video.media_files.first.values_at(:external_id, :size)
    assert_enqueued_with(job: GenerateScreenshotJob, args: [video.id])
    assert_no_enqueued_jobs(only: [GeneratePreviewJob, GenerateSpriteJob])
    assert_nil GeneratePreviewService.new(video: video).start
  end

  test "a scan puts episodes in their show, and asks for the show once" do
    stub_items([jellyfin_episode(1, 1, "Pilot", BYTES), jellyfin_episode(1, 2, "Tabula Rasa", BYTES.reverse, IndexNumberEnd: 3)])
    asked = stub_series([jellyfin_show(Overview: "A plane crashes.", PremiereDate: "2004-09-22T00:00:00.0000000Z",
      ProviderIds: {"Tvdb" => "73739"}, ImageTags: {"Primary" => "abc"})])
    ScanService.run(library_id: @library.id)

    show = Show.sole
    assert_equal ["Lost", "A plane crashes.", Date.new(2004, 9, 22), "73739"], show.values_at(:title, :details, :date, :tvdb_id)
    assert_equal [["Pilot", 1, nil], ["Tabula Rasa", 2, 3]], show.seasons.sole.episodes.order(:episode_number).pluck(:title, :episode_number, :last_episode_number)
    assert_enqueued_jobs 1, only: FetchShowPicturesJob
    assert_requested asked, times: 1

    stub_jellyfin(:get, "/Items/#{SHOW_ID}/Images/Primary", "jpeg", query: {maxWidth: 640, format: "Jpg"})
    stub_jellyfin(:get, "/Items/#{SHOW_ID}/Images/Backdrop", "wide", query: {maxWidth: 1920, format: "Jpg"})
    FetchShowPicturesJob.perform_now(show.id)
    assert_equal %w[jpeg wide], [show.reload.poster.download, show.backdrop.download]
  end

  test "episodes scanned before there were shows are filed by the next scan" do
    video = add_video
    video.update!(title: "Lost - S01E02 - Pilot", season: nil)
    stub_items([jellyfin_film(name: "Pilot", Type: "Episode", SeriesName: "Lost", SeriesId: SHOW_ID, ParentIndexNumber: 1, IndexNumber: 2)])
    stub_series([jellyfin_show])
    ScanService.run(library_id: @library.id)
    assert_equal ["Pilot", "S1 E2", "Lost"], [video.reload.title, video.episode_label, video.show.title]

    video.update!(title: "My own title")
    video.show.update!(title: "My own name")
    stub_items([jellyfin_film(name: "Pilot", Type: "Episode", SeriesName: "Lost", SeriesId: SHOW_ID, ParentIndexNumber: 2, IndexNumber: 1)])
    ScanService.run(library_id: @library.id)
    assert_equal ["My own title", "S2 E1", "My own name"], [video.reload.title, video.episode_label, video.show.title]
    assert_equal [2], Show.sole.seasons.map(&:number)
  end

  test "the same show on two servers is one show" do
    show = Show.create!(title: "Lost", tvdb_id: "73739")
    stub_items([jellyfin_episode(1, 1, "Pilot", BYTES)])
    stub_series([jellyfin_show(Name: "Lost (2004)", ProviderIds: {"Tvdb" => "73739"})])
    ScanService.run(library_id: @library.id)
    assert_equal [show, "Lost"], [Show.sole, Show.sole.title]
    assert_equal [[@server.id, SHOW_ID]], show.sources.pluck(:jellyfin_server_id, :external_id)
  end

  test "an episode of a show the server doesn't know is named after it" do
    stub_items([jellyfin_film(name: "Pilot", Type: "Episode", SeriesName: "Lost", ParentIndexNumber: 1, IndexNumber: 2)])
    backend.list_files(extensions: %w[mp4])
    assert_equal "Lost - S01E02 - Pilot", backend.details(PATH)[:title]
    assert_nil backend.episode(PATH)
  end

  test "the server's word for what something is beats the library's, but not somebody's" do
    song = jellyfin_film(name: "Vogue", id: "7" * 32, path: "/media/Vogue.mp4", Type: "MusicVideo")
    stub_items([jellyfin_film, song])
    stub_jellyfin_file(BYTES)
    stub_jellyfin_file(BYTES.reverse, id: "7" * 32)
    @library.update!(default_video_kind: "tv")
    ScanService.run(library_id: @library.id)
    film, video = Video.find_by!(title: "Heat"), Video.find_by!(title: "Vogue")
    assert_equal %w[movie music_video], [film.kind, video.kind]

    # Found before the server was asked, and one that somebody corrected
    film.update_columns(source_kind: nil, kind: "tv")
    video.choose_kind("other")
    ScanService.run(library_id: @library.id)
    assert_equal %w[movie other], [film.reload.kind, video.reload.kind]
  end

  test "the same film on two servers is one video with two copies" do
    folder = Pathname.new(Dir.mktmpdir("jellyfin", Rails.root.join("tmp")))
    File.binwrite("#{folder}/heat.mp4", BYTES)
    local = Library.create!(name: "Local", path: folder.relative_path_from(Rails.root).to_s, kind: "local")
    ScanService.run(library_id: local.id)

    stub_items([jellyfin_film])
    stub_jellyfin_file(BYTES)
    assert_no_difference("Video.count") { ScanService.run(library_id: @library.id) }

    video = Video.find_by!(path: "heat.mp4")
    assert_equal [nil, FILE_ID].to_set, video.media_files.map(&:external_id).to_set
    assert_nil video.title, "a video that's already known keeps its own details"
  ensure
    FileUtils.rm_rf(folder)
  end

  test "a scan follows a file that has a new id or a new path" do
    video = add_video
    stub_items([jellyfin_film(id: "c" * 32)])
    ScanService.run(library_id: @library.id)
    assert_equal ["c" * 32], video.media_files.reload.map(&:external_id)

    stub_items([jellyfin_film(id: "c" * 32, path: "/new/Heat.mp4")])
    assert_no_difference("Video.count") { ScanService.run(library_id: @library.id) }
    assert_equal ["new/Heat.mp4", "new/Heat.mp4"], [video.reload.path, video.media_files.first.path]
  end

  test "reads the original file in ranges, with the token" do
    add_video
    stub_jellyfin_file(BYTES)

    assert_equal BYTES[10..99], backend.read_range(PATH, 10..99)
    assert_equal BYTES[10..99], [].tap { |chunks| backend.stream_range(PATH, 10..99) { |chunk| chunks << chunk } }.join
    assert_requested(:get, /stream/, headers: {"Authorization" => /MediaBrowser .*Token="token"/}, times: 2)
    assert_equal "#{URL}/Videos/#{FILE_ID}/stream?mediaSourceId=#{FILE_ID}&static=true&ApiKey=token", backend.ffmpeg_input(PATH)
    assert_nil backend.direct_url(PATH), "a link would hand the browser the token"
  end

  test "refuses a whole file in place of a range" do
    add_video
    stub_request(:get, /stream/).to_return(status: 200, body: BYTES)
    assert_raises(IOError) { backend.stream_range(PATH, 10..99) { flunk } }
  end

  test "a file is only missing if the server still shows the library" do
    add_video
    item = "/Items/#{FILE_ID}"
    stub_jellyfin(:get, item, {"Id" => FILE_ID}, query: {userId: USER_ID})
    assert_equal :present, backend.file_status(PATH)

    stub_jellyfin(:get, item, status: 404, query: {userId: USER_ID})
    stub_views
    stub_items([jellyfin_film(id: "d" * 32)])
    assert_equal :missing, backend.file_status(PATH)

    stub_items([])
    assert_equal :unknown, backend.file_status(PATH)

    stub_views(["Shows", "e" * 32, "tvshows"])
    assert_equal :unknown, backend.file_status(PATH)

    stub_jellyfin(:get, item, status: 503, query: {userId: USER_ID})
    assert_equal :unknown, backend.file_status(PATH)
    assert_equal :unknown, backend.file_status("not/known.mp4")
  end

  test "notices when the server stops accepting the sign-in, and when it's offline" do
    stub_request(:get, "#{URL}/Users/Me").to_timeout
    assert_not backend.available?
    assert_equal "Unreachable", backend.status_label
    assert @server.reload.signed_in?

    @library.update_columns(reachability_checked_at: nil)
    stub_jellyfin(:get, "/Users/Me", status: 401)
    assert_not backend.available?
    assert_equal "Signed out", backend.status_label
    assert_equal [:unreachable, "Signed out"], @library.reachability_summary
    assert_not @server.reload.signed_in?
  end

  test "a file can only be copied if the account may download" do
    assert_not backend.copyable?
    stub_jellyfin(:get, "/Users/Me", jellyfin_user(downloads: true))
    assert backend.available?
    assert backend.copyable?
  end

  test "uses the server's picture: a frame of an episode, or a film's artwork" do
    add_video
    stub_request(:get, %r{/Images/}).to_return { |request| {body: request.uri.path.split("/").last} }

    {
      {Type: "Episode", ImageTags: {Primary: "1", Thumb: "2"}} => "Primary",
      {Type: "Movie", ImageTags: {Primary: "1"}, BackdropImageTags: ["3"]} => "Backdrop",
      {Type: "Movie", ImageTags: {Primary: "1"}} => "Primary",
      {Type: "Movie"} => nil
    }.each do |item, picture|
      stub_jellyfin(:get, "/Items/#{FILE_ID}", item, query: {userId: USER_ID})
      picture ? assert_equal(picture, backend.picture(PATH)) : assert_nil(backend.picture(PATH))
    end
  end

  private

  def backend = @library.backend

  def add_video
    video = Video.create!(path: PATH, library: @library)
    video.media_files.first.update!(external_id: FILE_ID)
    video
  end
end
