require "test_helper"

class WatchesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @video = videos(:video)
    @video.update_columns(duration: 1000)
  end

  test "saves the position, and the player starts there next time" do
    put video_watch_path(@video), params: {position: 432.5}, as: :json
    assert_response :no_content

    get video_path(@video)
    assert_select "#video-player[data-player-resume-value='432.5'][data-player-watch-url-value=?]", video_watch_path(@video)
    assert_select "head meta[name=turbo-cache-control][content=no-cache]"
  end

  test "each user has their own place" do
    put video_watch_path(@video), params: {position: 432.5}, as: :json
    sign_in_browser User.create!(issuer: "https://auth.example.com", subject: "sam")

    get video_path(@video)
    assert_select "#video-player[data-player-resume-value='0.0']"
    get root_path
    assert_select "#continue-watching", 0
  end

  test "refuses what isn't a position" do
    [nil, "", "soon", -1, "1e999", [1], {a: 1}].each do |position|
      put video_watch_path(@video), params: {position: position}, as: :json
      assert_response :unprocessable_entity, position.inspect
    end
    assert_empty Watch.all
  end

  test "a marker's page doesn't save or use a position" do
    get marker_path(@video.video_markers.create!(seconds: 10, end_seconds: 20))
    assert_select "#video-player:not([data-player-watch-url-value]):not([data-player-resume-value])"
  end

  test "home offers to continue, until it's removed" do
    put video_watch_path(@video), params: {position: 400}, as: :json
    get root_path
    assert_select "section", text: /10:00 left/ do
      assert_select "a[href=?]", video_path(@video)
    end

    get media_path(q: "video")
    assert_select "#continue-watching", 0

    delete video_watch_path(@video)
    assert_redirected_to root_path
    follow_redirect!
    assert_select "#continue-watching", 0
  end
end
