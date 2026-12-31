require "test_helper"

class VideoPanelTest < ActionDispatch::IntegrationTest
  test "a video's details can go to the left, shrink there, and come back" do
    get video_path(videos(:video))

    assert_select "head script", text: /canister-video-panel/
    assert_select ".video-panel[data-controller=video-panel]" do
      %w[left hidden bottom].each do |place|
        assert_select "button[data-video-panel-to-param=#{place}][aria-label]"
      end
    end
  end
end
