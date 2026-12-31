require "test_helper"

class PromotionsControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @marker = video_markers(:marker)
    @marker.update!(end_seconds: 8)
    @url = video_video_marker_promotion_path(@marker.video, @marker)
  end

  test "makes the video in the background, once" do
    assert_enqueued_jobs(1, only: PromoteMarkerJob) { 2.times { post @url } }

    assert_response :success
    assert_select "[role=status]", "Making the video…"
  end

  test "can be tried again after a failure" do
    @marker.update_columns(promotion: "failed")
    get video_path(@marker.video)
    assert_select "button", "Try again"
    assert_enqueued_jobs(1, only: PromoteMarkerJob) { post @url }
  end

  test "needs an end" do
    @marker.update!(end_seconds: nil)
    get video_path(@marker.video)
    assert_select "button", text: "Make video", count: 0

    assert_no_enqueued_jobs(only: PromoteMarkerJob) { post @url }
    assert_response :unprocessable_entity
  end

  test "links the video and its film to each other" do
    clip = Video.new(title: "Chase", path: "chase-1.mp4", library: Library.clips, made_from_marker: true)
    clip.checksums.build(checksum_type: "opensubtitles", hash_value: "0123")
    clip.save!
    @marker.update_columns(promoted_video_id: clip.id)

    get video_path(@marker.video)
    assert_select "a[href=?]", video_path(clip), text: "Open video"
    assert_select "a[href=?][download='Chase.mp4']", stream_video_path(clip, download: 1)

    get video_path(clip)
    assert_select "a[href=?]", video_path(@marker.video, t: 5.0), text: "Video Title"

    delete @url
    refute Video.exists?(clip.id)
    assert_select "button", "Make video"
  end
end
