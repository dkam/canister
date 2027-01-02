require "test_helper"

class VideoMarkersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @video = videos(:video)
    @video.update_columns(duration: 60)
    @marker = video_markers(:marker)
  end

  test "marks a moment without opening it" do
    assert_difference -> { @video.video_markers.count } do
      post video_video_markers_path(@video), params: {seconds: "12.3456", edit: ""}
    end

    assert_response :created
    assert_equal 12.35.to_d, @video.video_markers.last.seconds
    assert_select "turbo-stream[target=marker-list]"
    assert_select "turbo-stream[target=marker-editor]", 0
    assert_select "turbo-stream[target=quick-tags] [data-quick-tags-url-value='#{video_video_marker_tags_path(@video, @video.video_markers.last)}']"
  end

  test "marks a moment and opens it for editing" do
    post video_video_markers_path(@video), params: {seconds: "12", edit: "1"}

    assert_select "turbo-stream[target=marker-editor] input[name='video_marker[start_time]'][value='0:12']"
    assert_select "turbo-stream[target=quick-tags]", 0
  end

  test "tags a marker without touching the rest of it or an open editor" do
    patch video_video_marker_tags_path(@video, @marker), params: {video_marker: {tag_ids: [tags(:tag_1).id], title: "Other"}}, as: :json

    assert_response :success
    assert_equal ["Marker", [tags(:tag_1)]], [@marker.reload.title, @marker.tags.to_a]
    assert_select "turbo-stream[target=marker-list]", /Tag 1/
    assert_select "turbo-stream[target=marker-editor]", 0

    patch video_video_marker_tags_path(@video, @marker), params: {video_marker: {tag_ids: []}}, as: :json
    assert_empty @marker.reload.tags
  end

  test "rates a marker and changes nothing else" do
    patch video_video_marker_path(@video, @marker), params: {video_marker: {rating: 80, title: "Other"}}, as: :json

    assert_equal({"success" => true, "rating" => 80}, response.parsed_body)
    assert_equal ["Marker", 80], [@marker.reload.title, @marker.rating]
    get video_path(@video)
    assert_select "#marker-list [data-star-rating-rating-value='80']"
  end

  test "keeps a new marker within the video" do
    post video_video_markers_path(@video), params: {seconds: "99"}
    assert_equal 60, @video.video_markers.last.seconds
  end

  test "saves everything about a marker, and adds its people to the video" do
    @video.people = []
    save_marker(title: "Chase", start_time: "0:10", end_time: "0:20.5", tag_ids: ["", tags(:tag_1).id, tags(:tag_2).id], person_ids: ["", people(:person).id])

    assert_response :success
    @marker.reload
    assert_equal ["Chase", 10, 20.5.to_d], [@marker.title, @marker.seconds, @marker.end_seconds]
    assert_equal ["Tag 1", "Tag 2"], @marker.tags.map(&:name).sort
    assert_equal [people(:person)], @marker.people
    assert_equal [people(:person)], @video.reload.people
    assert_select "turbo-stream[target=person-cards]"
  end

  test "leaves the people on the page alone when nobody new is named" do
    save_marker(title: "Chase")
    assert_select "turbo-stream[target=person-cards]", 0
  end

  test "saves nothing when a time is wrong, and keeps what was entered" do
    save_marker(title: "Chase", end_time: "0:01", tag_ids: ["", tags(:tag_1).id])

    assert_response :unprocessable_entity
    assert_select "[role=alert]", /after the start/
    assert_select "option[selected]", "Tag 1"
    assert_equal ["Marker", []], [@marker.reload.title, @marker.tags.to_a]
  end

  test "edits only markers of the video in the address" do
    other = Video.new(title: "Other", path: "other.mp4")
    other.checksums.build(checksum_type: "opensubtitles", hash_value: "0123")
    other.save!

    assert_raises(ActiveRecord::RecordNotFound) { get edit_video_video_marker_path(other, @marker) }
  end

  test "opens a marker for editing" do
    get edit_video_video_marker_path(@video, @marker)
    assert_select "turbo-frame#marker-editor input[value=Marker]"
  end

  test "deletes a marker with its tags and people" do
    @marker.update!(tags: [tags(:tag_1)], people: [people(:person)])

    delete video_video_marker_path(@video, @marker)

    assert_response :success
    refute VideoMarker.exists?(@marker.id)
    assert_equal 0, Tagging.where(taggable_type: "VideoMarker").count
  end

  private

  def save_marker(**attributes)
    patch video_video_marker_path(@video, @marker), params: {video_marker: attributes}
  end
end
