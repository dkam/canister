require "test_helper"
require "support/show_test_helper"

class VideoKindsTest < ActiveSupport::TestCase
  include ShowTestHelper

  setup do
    @movies = Library.create!(name: "Movies", path: "/films", kind: "local")
    @bucket = Library.create!(name: "Sleeper", path: "s3://media", kind: "s3")
  end

  test "changing a library's types sorts its videos at once, apart from those somebody chose" do
    gig, holiday, chosen = %w[Gigs/a.mkv b.mkv Gigs/c.mkv].map { |path| create_item(Video, path, library: @bucket) }
    chosen.choose_kind("movie")
    assert_equal %w[other other movie], kinds(gig, holiday, chosen)

    @bucket.update!(folder_kinds: {"Gigs/" => "music_video"}, default_video_kind: "tv")
    assert_equal({"Gigs" => "music_video"}, @bucket.reload.folder_kinds)
    assert_equal %w[music_video tv movie], kinds(gig, holiday, chosen)

    chosen.reload.choose_kind(nil)
    assert_equal "music_video", chosen.reload.kind
    assert_not @bucket.update(folder_kinds: {"Gigs" => "nonsense"})
  end

  test "a video that moves is sorted again, unless somebody chose its type" do
    moved, chosen = %w[a.mkv b.mkv].map { |path| create_item(Video, path, library: @bucket) }
    chosen.choose_kind("music_video")
    [moved, chosen].each { |video| video.update!(library: @movies) }
    assert_equal %w[movie music_video], kinds(moved, chosen)
  end

  test "an episode leaves its show when somebody says it isn't TV, and goes back" do
    video = create_item(Video, "Lost S01E01 Pilot.mkv", library: @bucket)
    video.choose_kind("tv")
    assert_equal ["Lost", "Pilot"], [video.reload.show.title, video.display_title]

    video.choose_kind("movie")
    assert_equal [nil, nil, "Lost S01E01 Pilot"], [video.reload.season_id, video.episode_number, video.display_title]
    assert_empty Show.all
    EpisodeFiler.new(@bucket).file(video, video.path)
    assert_equal ["movie", nil], [video.reload.kind, video.season_id]

    video.choose_kind(nil)
    assert_equal ["tv", "Lost"], [video.reload.kind, video.show.title]
  end

  test "extras go with the film whose folder they're in" do
    film, making, sample, trailer = ["Heat/Heat.mkv", "Heat/Featurettes/More/Making.mkv", "Heat/Sample/heat-sample.mkv", "Heat/Heat.HD-trailer.mp4"]
      .map { |path| create_item(Video, path, library: @movies) }
    other = create_item(Video, "Heat 2/Heat 2.mkv", library: @movies)
    create_item(Video, "Heat/Featurettes/Making.mkv", library: @bucket)

    assert_equal [making, trailer, sample].to_set, film.extras.to_set
    assert_equal [film] * 3, [making, sample, trailer].map(&:film)
    assert_empty other.extras
    assert_nil film.film
  end

  test "in a folder of many films, extras go by name" do
    heat, alien = %w[Heat.mkv Alien.mkv].map { |path| create_item(Video, path, library: @movies) }
    trailer = create_item(Video, "Heat-trailer.mkv", library: @movies)
    lost = create_item(Video, "Trailers/Else.mkv", library: @movies)
    assert_equal [[trailer], []], [heat, alien].map { |film| film.extras.to_a }
    assert_equal [heat, nil], [trailer, lost].map(&:film)
  end

  def kinds(*videos) = videos.map { |video| video.reload.kind }
end
