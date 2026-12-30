require "test_helper"

class PlayerShapeTest < ActionDispatch::IntegrationTest
  setup { @video = videos(:video) }

  test "the player starts with the shape of its video" do
    @video.update_columns(width: 640, height: 480)

    get video_path(@video)
    assert_select "#video-player[style='--video-shape: 640 / 480']"
  end

  test "a video of unknown size leaves the shape to the stylesheet" do
    @video.update_columns(width: nil, height: 480)

    get video_path(@video)
    assert_select "#video-player:not([style])"
  end
end
