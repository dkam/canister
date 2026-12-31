require "test_helper"

# Taking a picture of any moment used to put the address's own words into a shell command
class ScreenshotsTest < ActionDispatch::IntegrationTest
  setup do
    @dir = Pathname.new(Dir.mktmpdir("screenshots", Rails.root.join("tmp")))
    assert system("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=red:size=64x36:rate=5:duration=5", "-pix_fmt", "yuv420p", @dir.join("film.mp4").to_s)
    library = Library.create!(name: "Films", kind: "local", path: @dir.relative_path_from(Rails.root).to_s)
    @video = videos(:video)
    @video.update_columns(path: "film.mp4", library_id: library.id, duration: 5)
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "nothing in the address is run" do
    command = "1;touch #{@dir}/ran;"
    [screenshot_video_path(@video, seconds: command), screenshot_video_path(@video, seconds: 1, width: "1';touch #{@dir}/ran;'"),
      webp_video_path(@video, seconds: command)].each do |address|
      get address
      assert_response :success
      refute_path_exists @dir.join("ran"), address
    end
  end

  test "there's no address for a picture of any moment" do
    assert_raises(ActionController::RoutingError) { get "/videos/#{@video.id}/screenshot/1" }
  end
end
