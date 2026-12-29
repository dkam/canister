require "test_helper"
require "support/show_test_helper"

class ContinueWatchingTest < ActiveSupport::TestCase
  include ShowTestHelper

  setup do
    @user = User.create!(issuer: "https://auth.example.com", subject: "dan")
    @show = create_show("Lost", {0 => 1, 1 => 2, 2 => 2})
    @one, @two, @three, @four = [[1, 1], [1, 2], [2, 1], [2, 2]].map { |season, number| @show.episodes.find_by!(episode_number: number, seasons: {number: season}) }
  end

  test "a show has one entry, which moves on as episodes are finished" do
    assert_empty entries
    watch(@one, 400)
    assert_equal [[@one, 400.0]], entries
    watch(@one, 950)
    assert_equal [[@two, nil]], entries
    watch(@two, 950)
    assert_equal [[@three, nil]], entries, "on to the next season, not the specials"
    watch(@four, 5)
    assert_equal [[@three, nil]], entries, "a glance at another doesn't count"
    watch(@three, 950)
    watch(@four, 950)
    assert_empty entries
  end

  test "skips what's been seen, in any version" do
    create_episode(@show, 1, 2, height: 2160)
    watch(@two, 950)
    watch(@one, 950)
    assert_equal [[@three, nil]], entries
  end

  test "films and shows are together, the latest first" do
    film = create_item(Video, "film.mp4", duration: 6000)
    watch(film, 100)
    watch(@one, 950)
    assert_equal [@two, film], entries.map(&:first)
    watch(film, 200)
    assert_equal [film, @two], entries.map(&:first)
  end

  test "a show that was taken out comes back when more of it is watched" do
    watch(@one, 950)
    @user.watches.update_all(continuing: false)
    assert_empty entries
    watch(@three, 500)
    assert_equal [[@three, 500.0]], entries
  end

  test "somebody else's watching doesn't count" do
    watch(@one, 950)
    other = User.create!(issuer: "https://auth.example.com", subject: "sam")
    assert_empty ContinueWatching.new(other).entries
  end

  private

  def watch(video, position)
    travel 1.minute
    @user.watch_of(video).reached(position)
  end

  def entries = ContinueWatching.new(@user).entries.map { |entry| [entry.video, entry.watch&.resume_at] }
end
