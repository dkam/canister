require "test_helper"
require "support/show_test_helper"

# The link that endless_controller.js follows as the page is scrolled
class LoadMoreTest < ActionDispatch::IntegrationTest
  include ShowTestHelper

  setup { MediaItem.destroy_all }

  test "following the link shows everything once, in every order" do
    100.times { |n| create_item(Image, "#{n}.jpg", title: "Picture #{n}") }

    %w[created_at title random].each do |sort|
      get images_path(sort: sort)
      assert_select "p", /\A\s*100 items\s*\z/
      first = shown

      assert_equal Image.count, all_pages(first).uniq.size, sort
    end
  end

  test "a random order is a new one each time the page opens, and stays with its link" do
    60.times { |n| create_item(Image, "#{n}.jpg") }

    get images_path(sort: "random")
    first, link = shown, more
    get images_path(sort: "random")
    assert_not_equal first, shown

    get link
    second = shown
    get link
    assert_equal second, shown
  end

  test "markers have a random order too" do
    video = create_item(Video, "film.mp4", duration: 1000)
    30.times { |n| video.video_markers.create!(seconds: n) }

    get markers_path(sort: "random")
    first = shown
    assert_equal VideoMarker.count, all_pages(first).uniq.size
  end

  test "shows load in each of the page's views, with the filters" do
    50.times { |n| create_show("Show #{n}", {1 => 1}, rating: 80) }

    get tv_path(rating: 60)
    assert_select "[data-endless-list=grid] > a", 48
    assert_match "rating=60", more
    get more, headers: {"Turbo-Frame" => "endless"}
    assert_select "nav", false
    %w[grid list wall].each { |name| assert_select "[data-endless-list=#{name}] > *", 2 }
    assert_nil more
    assert_select "a", "Start from the beginning"
  end

  private

  def more = css_select("[data-endless-target=more] a").first&.[]("href")

  def shown = css_select("[data-endless-list=grid] > a").map { |card| card["href"] }

  def all_pages(cards)
    while (link = more)
      get link
      assert_response :success
      cards += shown
    end
    cards
  end
end
