require "test_helper"

class MarkersControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    VideoMarker.destroy_all
    @video = videos(:video)
    @chase = create("Car chase", 10, tags: [tags(:tag_1), tags(:tag_2)], created_at: 2.days.ago)
    @talk = create(nil, 20.5, tags: [tags(:tag_1)], people: [people(:person)], created_at: 1.day.ago)
  end

  test "shows every marker, newest first, linked to its page" do
    get markers_path
    assert_response :success
    assert_equal [@talk, @chase], shown
    assert_select "p", text: "Clip not ready yet", count: 2
  end

  test "plays the clip once there is one" do
    @chase.clip.attach(io: StringIO.new("clip"), filename: "clip.mp4", content_type: "video/mp4")
    get markers_path
    assert_select "video[muted][loop]", 1
  end

  test "a marker's page plays only that marker" do
    @chase.update!(end_seconds: 15)
    get marker_path(@chase)
    assert_select "#video-player[data-player-start-value='10.0'][data-player-until-value='15.0']"
    assert_select "a[href=?]", video_path(@video, t: 10.0), text: "View in video"
    assert_select "button[data-controller=marker-loop]"
    assert_select "button", "Make video"
  end

  test "a marker's page shows the first frame of its clip, and not the video's picture" do
    get marker_path(@chase)
    assert_select "#video-player[data-player-poster-value='']"

    # Red for a second, and then blue
    Dir.mktmpdir do |dir|
      clip = File.join(dir, "clip.mp4")
      assert system("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=red:size=64x36:rate=5:duration=1",
        "-f", "lavfi", "-i", "color=blue:size=64x36:rate=5:duration=1", "-filter_complex", "concat", "-pix_fmt", "yuv420p", clip)
      File.open(clip) { |file| @chase.clip.attach(io: file, filename: "clip.mp4", content_type: "video/mp4") }
    end
    get marker_path(@chase)
    get css_select("#video-player").first["data-player-poster-value"]
    assert_response :success
    assert_equal "image/jpeg", response.media_type
    red, _, blue = Vips::Image.new_from_buffer(response.body, "").getpoint(32, 18)
    assert_operator red, :>, 200
    assert_operator blue, :<, 50
  end

  test "the player follows the setting to loop by default" do
    get marker_path(@chase)
    assert_select "#video-player[data-player-loop-markers-value=false]"

    Setting.current.update!(loop_markers: true)
    get marker_path(@chase)
    assert_select "#video-player[data-player-loop-markers-value=true]"
  end

  test "a spot plays for a few seconds, with nothing to loop" do
    get marker_path(@talk)
    assert_select "#video-player[data-player-start-value='20.5'][data-player-until-value='30.5']"
    assert_select "button[data-controller=marker-loop]", 0
    assert_select "button", text: "Make video", count: 0
  end

  test "a video's page plays all of it, and can loop the markers that end" do
    @chase.update!(end_seconds: 15)
    get video_path(@video)
    assert_select "#video-player:not([data-player-until-value])"
    assert_select "#marker-list button[data-controller=marker-loop]", 1
    assert_select "a[href=?]", marker_path(@talk), text: "View marker"
  end

  test "filters, searches and sorts" do
    {
      {tags: [tags(:tag_1).id]} => [@talk, @chase],
      {tags: [tags(:tag_1).id, tags(:tag_2).id]} => [@chase],
      {filter_people: [people(:person).id]} => [@talk],
      {tags: [tags(:tag_2).id], filter_people: [people(:person).id]} => [],
      {q: "chase car"} => [@chase],
      {q: "person"} => [@talk],
      {q: "video title"} => [@talk, @chase],
      {q: "100%"} => [],
      {sort: "title", direction: "asc"} => [@chase, @talk],
      {direction: "asc"} => [@chase, @talk]
    }.each do |query, expected|
      get markers_path(query)
      assert_response :success
      assert_equal expected, shown, query.inspect
    end
  end

  test "filters and sorts by rating, and shows it" do
    @chase.update!(rating: 80)
    @talk.update!(rating: 40)
    {
      {rating: 60} => [@chase],
      {rating: 40} => [@talk, @chase],
      {rating: 100} => [],
      {sort: "rating"} => [@chase, @talk],
      {sort: "rating", direction: "asc"} => [@talk, @chase]
    }.each do |query, expected|
      get markers_path(query)
      assert_equal expected, shown, query.inspect
    end
    assert_select "input[type=radio][name=rating]"

    get marker_path(@chase)
    assert_select "[data-star-rating-rating-value='80'][data-star-rating-param-value=video_marker][data-star-rating-url-value=?]", video_video_marker_path(@video, @chase)
  end

  test "sorts by the name on the card, for markers without a title as well" do
    @talk.update!(title: nil)
    @chase.update!(title: "zoo")
    plain = @talk.video.video_markers.create!(seconds: 1)
    expected = [@talk, @chase, plain].sort_by { |marker| marker.label.downcase }

    get markers_path(sort: "title", direction: "asc")
    assert_equal expected, shown
    get markers_path(sort: "title", direction: "desc")
    assert_equal expected.reverse, shown
  end

  test "tags and people link to their markers" do
    get tags_path
    assert_select "a[href=?]", markers_path(tags: [tags(:tag_1).id]), text: "2 markers"

    get person_path(people(:person))
    assert_select "a[href=?]", markers_path(filter_people: [people(:person).id]), text: "1 marker"
  end

  test "a new or moved marker gets a clip, and a renamed one keeps its own" do
    assert_enqueued_with(job: GenerateMarkerClipJob) { @video.video_markers.create!(seconds: 1) }
    assert_enqueued_with(job: GenerateMarkerClipJob, args: [@chase.id]) { @chase.update!(end_seconds: 15) }
    assert_no_enqueued_jobs(only: GenerateMarkerClipJob) { @chase.update!(title: "Chase", tags: []) }
  end

  test "the jobs page makes the missing clips" do
    @chase.clip.attach(io: StringIO.new("clip"), filename: "clip.mp4", content_type: "video/mp4")
    assert_enqueued_jobs(1, only: GenerateMarkerClipJob) { BatchEnqueueJob.perform_now("marker_clips") }
  end

  private

  def create(title, seconds, **attributes)
    @video.video_markers.create!(title: title, seconds: seconds, **attributes)
  end

  def shown
    css_select("a[data-controller=marker-card]").map { |link|
      VideoMarker.find(link["href"].split("/").last)
    }
  end
end
