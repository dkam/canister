require "test_helper"

class MarkersControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    VideoMarker.destroy_all
    @video = videos(:video)
    @chase = create("Car chase", 10, tags: [tags(:tag_1), tags(:tag_2)], created_at: 2.days.ago)
    @talk = create(nil, 20.5, tags: [tags(:tag_1)], people: [people(:person)], created_at: 1.day.ago)
  end

  test "shows every marker, newest first, linked to its moment" do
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
      {sort: "title", direction: "desc"} => [@chase, @talk],
      {direction: "asc"} => [@chase, @talk]
    }.each do |query, expected|
      get markers_path(query)
      assert_response :success
      assert_equal expected, shown, query.inspect
    end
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
      VideoMarker.find_by!(seconds: link["href"][/t=([\d.]+)/, 1])
    }
  end
end
