require "test_helper"
require "support/tmdb_test_helper"

class VideoPanelTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include TmdbTestHelper

  test "a video's details can go to the left, shrink there, and come back" do
    get video_path(videos(:video))
    assert_movable_panel
  end

  test "a film's details can as well" do
    get video_path(princess_bride)
    assert_movable_panel
    assert_select ".video-panel #markers"
    assert_select ".video-panel h1", 0
  end

  private

  def assert_movable_panel
    assert_select "head script", text: /canister-video-panel/
    assert_select ".video-panel[data-controller=video-panel]" do
      %w[left hidden bottom].each do |place|
        assert_select "button[data-video-panel-to-param=#{place}][aria-label]"
      end
    end
  end
end
