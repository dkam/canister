require "test_helper"

# "Use this frame", for a video and for a marker, with pictures taken from a real file
class PickedPicturesTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  # Red for two seconds, then blue for eight
  setup do
    @dir = Pathname.new(Dir.mktmpdir("pictures", Rails.root.join("tmp")))
    assert system("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=red:size=64x36:rate=10:duration=2",
      "-f", "lavfi", "-i", "color=blue:size=64x36:rate=10:duration=8", "-filter_complex", "concat", "-pix_fmt", "yuv420p", @dir.join("film.mp4").to_s)
    library = Library.create!(name: "Films", kind: "local", path: @dir.relative_path_from(Rails.root).to_s)
    @video = Video.create!(library: library, path: "film.mp4", duration: 10)
    @marker = @video.video_markers.create!(seconds: 1, end_seconds: 6)
    clear_enqueued_jobs
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "a video's picture is the frame that was picked, at a new address" do
    ScreenshotService.generate(@video)
    usual = poster(video_path(@video))
    assert_equal :blue, colour(usual)

    perform_enqueued_jobs(only: GenerateScreenshotJob) { post video_picture_path(@video), params: {at: 1} }
    assert_response :accepted
    picked = poster(video_path(@video))
    assert_not_equal usual, picked
    assert_equal :red, colour(picked)
    assert_equal 1, @video.screenshots.reload.sole.timecode
    assert_select "div", /Picture from 0:01/

    perform_enqueued_jobs(only: GenerateScreenshotJob) { delete video_picture_path(@video) }
    assert_redirected_to video_path(@video)
    assert_equal :blue, colour(poster(video_path(@video)))
    assert_select "div", text: /Picture from/, count: 0
  end

  test "a marker's picture is the frame that was picked, and leaves the video's alone" do
    perform_enqueued_jobs(only: GenerateMarkerPictureJob) { post marker_picture_path(@marker), params: {at: 4} }
    assert_equal :blue, colour(poster(marker_path(@marker)))
    assert_nil @video.reload.picture_seconds

    perform_enqueued_jobs { delete marker_picture_path(@marker) }
    assert_redirected_to marker_path(@marker)
    refute_predicate @marker.reload.picture, :attached?
  end

  test "the time stays inside the video" do
    {"99" => 9.75, "-5" => 0, "3.14159" => 3.142}.each do |at, expected|
      post video_picture_path(@video), params: {at: at}
      assert_equal expected, @video.reload.picture_seconds
    end
  end

  test "a frame that the file no longer has gives the usual picture" do
    @video.update_columns(picture_seconds: 50)
    ScreenshotService.generate(@video)
    assert_equal 2, @video.screenshots.sole.timecode
  end

  test "a frame picked while another picture is being taken isn't overwritten" do
    Video.find(@video.id).update_columns(picture_seconds: 1)
    ScreenshotService.generate(@video)
    assert_empty @video.screenshots.reload
  end

  test "a clip made from a marker keeps its frame, unless it's outside the clip" do
    found = [4, 8].map do |at|
      @marker.update!(picture_seconds: at)
      MarkerPromoter.new(@marker).send(:picture_seconds)
    end
    assert_equal [3.0, nil], found
  end

  private

  def poster(page)
    get page
    assert_response :success
    css_select("#video-player").first["data-player-poster-value"]
  end

  def colour(address)
    page = @response
    get address
    assert_response :success
    red, _, blue = Vips::Image.new_from_buffer(response.body, "").getpoint(32, 18)
    red > blue ? :red : :blue
  ensure
    @response = page if page
  end
end
