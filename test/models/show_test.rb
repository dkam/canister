require "test_helper"
require "support/show_test_helper"

class ShowTest < ActiveSupport::TestCase
  include ShowTestHelper

  test "the same show is recognised by an id, or by its name and year" do
    lost = Show.create!(title: "Lost", date: "2004-09-22", tvdb_id: "73739")

    assert_equal lost, Show.matching(title: "Perdidos", tvdb_id: "73739")
    assert_equal lost, Show.matching(title: "lost", date: Date.new(2004, 1, 1))
    assert_equal lost, Show.matching(title: "Lost", tmdb_id: "4607"), "no id in common, and none that differs"
    assert_nil Show.matching(title: "Lost", tvdb_id: "1")
    assert_nil Show.matching(title: "Lost", date: Date.new(2021, 1, 1))
    assert_nil Show.matching(title: "Lost Girl")
  end

  test "episodes lead to each other across seasons, and specials only to specials" do
    show = create_show("Lost", {1 => 2, 2 => 1, 0 => 2})
    one, two, three = [[1, 1], [1, 2], [2, 1]].map { |season, number| episode(show, season, number) }

    assert_equal [two, three, nil], [one, two, three].map(&:next_episode)
    assert_equal [nil, one, two], [one, two, three].map(&:previous_episode)
    assert_equal episode(show, 0, 2), episode(show, 0, 1).next_episode
    assert_nil create_item(Video, "film.mp4").next_episode
  end

  test "a file with two episodes leads past both" do
    show = create_show("Lost", {1 => 3})
    episode(show, 1, 2).destroy!
    double = episode(show, 1, 1).tap { |video| video.update!(last_episode_number: 2) }
    assert_equal episode(show, 1, 3), double.next_episode
    assert_equal ["S1 E1–2", "Lost - S01E01 - Lost 1x1"], [double.episode_label, double.full_title]
  end

  test "the next episode is the version in the same library, or else the best" do
    here, there = %w[Here There].map { |name| Library.create!(name: name, path: "/#{name}") }
    show = create_show("Lost", {})
    first = create_episode(show, 1, 1, library: here)
    good = create_episode(show, 1, 2, library: there, height: 2160)
    create_episode(show, 1, 2, library: there, height: 720)
    assert_equal good, first.next_episode

    same = create_episode(show, 1, 2, library: here, height: 480)
    assert_equal same, first.next_episode
    assert_equal [[first], [good, *show.seasons.sole.episodes.where(height: 720), same]], show.seasons.sole.episode_versions
    assert_equal({show.id => [1, 2]}, Show.counts([show]))
  end

  test "a show goes with its last episode, and its server with it" do
    show = create_show("Lost", {1 => 1, 2 => 1})
    show.add_tag("Drama")
    episode(show, 1, 1).destroy!
    assert_equal [2], show.seasons.reload.map(&:number)
    episode(show, 2, 1).destroy!
    assert_not Show.exists?(show.id)
    assert_empty Tagging.where(taggable_type: "Show")
  end

  test "seasons are in the order to watch them" do
    show = create_show("Lost", {0 => 1, 2 => 1, 1 => 1})
    show.seasons.create!(number: nil)
    assert_equal ["Season 1", "Season 2", "Specials", "Other episodes"], show.reload.ordered_seasons.map(&:label)
  end

  private

  def episode(show, season, number) = show.episodes.find_by!(episode_number: number, seasons: {number: season})
end
