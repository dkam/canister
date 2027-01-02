require "test_helper"
require "support/show_test_helper"

class Shows::UnfiledControllerTest < ActionDispatch::IntegrationTest
  include ShowTestHelper

  test "lists the TV that isn't in a show, until somebody files it" do
    library = Library.create!(name: "TV Shows", path: "/tv")
    show = create_show("Lost", {})
    create_episode(show, 1, 1, library: library)
    stray = create_item(Video, "Lost/The Lost Pilot.mkv", library: library)
    create_item(Video, "Lost/Extras/Cast.mkv", library: library)

    get tv_path
    assert_select "a[href='#{shows_unfiled_path}']", "1 video not in a show"
    get shows_unfiled_path
    assert_select "main li a[href='#{video_path(stray)}']", 1
    assert_select "a", text: "Choose its show", count: 1

    get video_episode_path(stray, from: "unfiled")
    assert_select "input[type=hidden][name=from][value=unfiled]"
    patch video_episode_path(stray), params: {show: show.id, season: "0", number: "1", from: "unfiled"}
    assert_redirected_to shows_unfiled_path
    follow_redirect!
    assert_select "p", /All of your TV is in a show/
    get tv_path
    assert_select "a[href='#{shows_unfiled_path}']", 0
  end

  test "the wall of posters links to them too" do
    create_show("Lost", {1 => 1}, tmdb: {"name" => "Lost"})
    create_item(Video, "Pilot.mkv", library: Library.create!(name: "TV Shows", path: "/tv"))
    get tv_path
    assert_select "form a[href='#{shows_unfiled_path}']", "1 video not in a show"
  end
end
