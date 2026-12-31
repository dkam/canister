require "test_helper"
require "support/tmdb_test_helper"
require "support/show_test_helper"

class VideoEpisodesTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include ShowTestHelper

  setup do
    MediaItem.destroy_all
    Show.destroy_all
    @movies = Library.create!(name: "Movies", path: "/films", kind: "local")
    @pilot = create_item(Video, "Fist of Fun/Unbroadcast Pilot.mkv", library: @movies)
  end

  test "files a video under a new show, where scans leave it" do
    get video_path(@pilot)
    assert_select "a[href=?]", video_episode_path(@pilot), "Add to a TV show"
    get video_episode_path(@pilot)
    assert_response :success

    choose show: "new:Fist of Fun (1995)", season: "0", number: "1"
    assert_redirected_to video_path(@pilot)
    show = Show.sole
    assert_equal ["Fist of Fun", 1995, show], [show.title, show.date.year, @pilot.reload.show]
    assert_equal ["Special 1", "tv", "Unbroadcast Pilot"], [@pilot.episode_label, @pilot.kind, @pilot.display_title]

    scan
    @movies.update!(find_shows: false)
    scan
    assert_equal show, @pilot.reload.show
    follow_redirect!
    assert_select "a[href=?]", video_episode_path(@pilot), "Change its show or episode"

    # The same title again is the same show
    other = create_item(Video, "Fist of Fun/Live.mkv", library: @movies)
    get video_episode_path(other)
    assert_select "#show option[selected][value=?]", show.id
    choose other, show: "new:fist of fun", season: "", number: ""
    assert_equal ["Other episodes", show], [other.reload.season.label, other.show]
  end

  test "corrects what the file says, and goes back to it" do
    video = create_item(Video, "Lost/S01E02.mkv", library: @movies)
    scan(video)
    lost = video.reload.show
    other = create_show("Found", {1 => 1})

    choose video, show: other.id, season: "2", number: "3", last_number: "4"
    assert_equal [other, "S2 E3–4"], [video.reload.show, video.episode_label]
    refute Show.exists?(lost.id)
    scan(video)
    assert_equal other, video.reload.show
    get video_episode_path(video)
    assert_select "#number[value='3']"

    delete video_episode_path(video)
    assert_equal ["Lost", "S1 E2", false], [video.reload.show.title, video.episode_label, video.episode_chosen?]
    assert_equal [1], other.reload.seasons.map(&:number)
  end

  test "a type that isn't TV takes it out, and choosing a show makes it TV" do
    @pilot.choose_kind("movie")
    choose show: "new:Fist of Fun", season: "0", number: "1"
    assert @pilot.reload.kind_tv?
    patch video_kind_path(@pilot), params: {kind: "other"}
    assert_equal [nil, false, "other"], [@pilot.reload.season_id, @pilot.episode_chosen?, @pilot.kind]
    assert_empty Show.all
  end

  test "asks TMDB about the show, even one that it knows" do
    Setting.current.update!(tmdb_key: TmdbTestHelper::KEY)
    show = create_show("Lost", {1 => 1}, tmdb_match: "found", tmdb_id: "1", tmdb: {"title" => "Lost"}, tmdb_looked_at: Time.current)
    assert_enqueued_with(job: MatchShowJob, args: [show.id, {refresh: true}]) { choose show: show.id, season: "2", number: "1" }
  end

  test "says what's wrong, and changes nothing" do
    show = create_show("Lost", {1 => 1})
    [
      {show: "", season: "1", number: "1"}, {show: "new: ", season: "1", number: "1"}, {show: "missing", season: "1", number: "1"},
      {show: show.id, season: "one", number: "1"}, {show: show.id, season: "1", number: "3", last_number: "2"},
      {show: "new:Found", season: "1", number: "-1"}, {show: show.id, season: "1", last_number: "2"}
    ].each do |params|
      choose(**params)
      assert_response :unprocessable_entity
      assert_select "[role=alert]"
    end
    assert_select "#season[value='1']"
    assert_equal [nil, 1], [@pilot.reload.season_id, Show.count]
  end

  test "a clip made from a marker has no episode" do
    clip = create_item(Video, "chase.mp4", library: @movies, made_from_marker: true)
    get video_path(clip)
    assert_select "a[href=?]", video_episode_path(clip), count: 0
    assert_raises(ActiveRecord::RecordNotFound) { get video_episode_path(clip) }
  end

  private

  def choose(video = @pilot, **params) = patch(video_episode_path(video), params: params)

  def scan(video = @pilot) = EpisodeFiler.new(@movies.reload).file(video.reload, video.path)
end
