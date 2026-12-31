require "test_helper"
require "support/show_test_helper"

class QuickSearchTest < ActiveSupport::TestCase
  include ShowTestHelper

  setup { MediaItem.destroy_all }

  test "finds every kind of thing, a few of each" do
    show = create_show("Harbour Lights")
    video = create_item(Video, "a.mp4", title: "Harbour Film")
    image = create_item(Image, "b.jpg", title: "Harbour at dusk")
    person = Person.create!(name: "Ann Harbour")
    tag = Tag.create!(name: "harbour")
    10.times { |n| create_item(Video, "many#{n}.mp4", title: "Harbour #{n}") }

    found = find("harbour")
    assert_equal [show], found[:shows]
    assert_equal QuickSearch::LIMITS[:videos], found[:videos].size
    assert_equal [image], found[:images]
    assert_equal [person], found[:people]
    assert_equal [tag], found[:tags]
    assert_equal :tags, found.keys.first, "the exact match goes first"
    assert_equal [video], find("harb film")[:videos]
  end

  test "puts the likeliest title first, and what only the path has last" do
    path = create_item(Video, "matrix/z.mp4", title: "Another")
    word = create_item(Video, "1.mp4", title: "The Matrix")
    start = create_item(Video, "2.mp4", title: "Matrix Reloaded")
    exact = create_item(Video, "3.mp4", title: "Matrix")

    assert_equal [exact, start, word, path], find("matrix")[:videos]
  end

  test "a show stands for its episodes, but an episode can be found by name" do
    show = create_show("Harbour", {1 => 2})
    episode = create_episode(show, 1, 3, title: "The Storm", path: "Harbour/s01e03.mkv")

    assert_equal({shows: [show]}, find("harbour"))
    assert_equal({videos: [episode]}, find("harbour storm"))
  end

  test "finds people by their other names" do
    person = Person.create!(name: "Marshall Mathers", alias_names: "Eminem")

    assert_equal({people: [person]}, find("eminem"))
  end

  test "punctuation is only punctuation" do
    video = create_item(Video, "a.mp4", title: "Mission: Impossible (1996)")
    tag = Tag.create!(name: "100%")

    ["mission: impossible", "impossible (1996)", "Mission: Impossible (1996)", "mission?"].each { |words| assert_equal [video], find(words)[:videos], words }
    assert_equal({tags: [tag]}, find("0%"))
    ["", " ", "%", "\"", "' OR zz", "(", "\\", "*", "AND", "x" * 5000].each { |words| assert_nil find(words)[:videos], words }
  end

  private

  def find(query) = QuickSearch.new(query).groups.to_h { |group| [group.kind, group.items] }
end
