require "test_helper"
require "support/tmdb_test_helper"

class ShowTmdbTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include TmdbTestHelper

  test "a show, its seasons and its episodes get TMDB's details" do
    show = lost
    assert_equal ["LOST", "Lost", "About LOST.", Date.new(2004, 9, 22), "TV-14"], [show.title, show.former_title, show.known_details, show.known_date, show.certificate]
    assert_equal [{"name" => "Matthew Fox", "role" => "Jack", "picture" => "/fox.jpg"}], show.cast
    assert_equal "About season 1.", show.seasons.sole.tmdb["details"]
    first, second = show.episodes.order(:episode_number).to_a
    assert_equal [nil, "Tabula Rasa", "About Tabula Rasa.", Date.new(2004, 9, 22)], [second.title, second.display_title, second.film_details, second.release_date]
    assert_equal "Pilot (1)", first.display_title
    assert_includes Video.full_search("tabula"), second
    assert show.poster.attached? && show.backdrop.attached?
  end

  test "whatever somebody typed is shown instead" do
    show = lost
    episode = show.episodes.first
    show.update!(title: "Mine", details: "My details", date: "2000-01-01")
    episode.update!(title: "My episode", details: "My words")
    MatchShowJob.perform_now(show.id, refresh: true)
    show.reload
    assert_equal ["Mine", "My details", 2000], [show.title, show.known_details, show.known_date.year]
    assert_equal ["My episode", "My words"], [episode.reload.display_title, episode.film_details]
    show.remove_tmdb
    assert_equal "Mine", show.reload.title
  end

  test "a title typed before the match stays" do
    connect_tmdb
    stub_shows(series(4607, "Lost", "2004-09-22", {1 => %w[Pilot]}))
    show = show_of("lst/S01E01.mkv")
    show.update!(title: "lost")
    assert_equal ["found", "lost", nil], match_show(show).values_at(:tmdb_match, :title, :former_title)
  end

  test "removing a match gives back what the files say, for good" do
    show = lost
    perform_enqueued_jobs(only: FetchShowPicturesJob) { show.remove_tmdb }
    show = Show.find(show.id)
    assert_equal ["removed", "Lost", nil, nil, nil], show.values_at(:tmdb_match, :title, :former_title, :tmdb, :tmdb_id)
    assert_equal ["Episode 1", "Rasa"], show.episodes.order(:episode_number).map(&:display_title)
    assert_not show.poster.attached? || show.backdrop.attached?
    assert_no_enqueued_jobs(only: MatchShowJob) { Show.look_up }
  end

  test "a media server's picture stays" do
    show = lost
    show.poster.attach(io: StringIO.new(JPEG), filename: "poster.jpg", content_type: "image/jpeg")
    perform_enqueued_jobs(only: FetchShowPicturesJob) { show.remove_tmdb }
    show = Show.find(show.id)
    assert show.poster.attached?
    assert_not show.backdrop.attached?
  end

  test "a file with two episodes has both titles, and an episode without one keeps the file's" do
    connect_tmdb
    stub_shows(series(1, "Lost", "2004-09-22", {1 => ["Exodus (1)", "Exodus (2)", "Episode 3", "Red", "Blue"]}))
    show = match_show(show_of("Lost/Lost.S01E01E02.mkv", "Lost/Lost.S01E03.Deer.mkv", "Lost/Lost.S01E04-E05.mkv"))
    assert_equal ["Exodus", "Deer", "Red / Blue"], show.episodes.order(:episode_number).map(&:display_title)
  end

  test "a scan looks up new shows, and those with new episodes, once each" do
    show = lost
    assert_no_enqueued_jobs(only: MatchShowJob) { Show.look_up(@tv) }
    travel 1.minute
    show_of("Lost/Season 1/Lost.S01E03.mkv", "Lost/Season 1/Lost.S01E04.mkv")
    other = show_of("Suits/Suits.S01E01.mkv")
    assert_enqueued_jobs(2, only: MatchShowJob) { Show.look_up(@tv) }
    assert_equal [show, other].to_set, Show.to_look_up.to_set
    match_show(show)
    assert_equal [other], Show.to_look_up.to_a
    assert_requested :get, %r{/search/tv}, times: 1

    Setting.current.update!(tmdb_key: nil)
    assert_no_enqueued_jobs(only: MatchShowJob) { Show.look_up }
  end

  test "new episodes are asked about again, and old details before they're too old to keep" do
    show = lost
    assert_no_enqueued_jobs(only: MatchShowJob) { RefreshShowsJob.perform_now }
    show.update_columns(tmdb_looked_at: 4.days.ago)
    show.episodes.update_all(created_at: 5.days.ago)
    assert_enqueued_with(job: MatchShowJob, args: [show.id, {refresh: true}]) { RefreshShowsJob.perform_now }
    show.episodes.update_all(created_at: 1.year.ago)
    assert_no_enqueued_jobs(only: MatchShowJob) { RefreshShowsJob.perform_now }
    show.update_columns(tmdb_looked_at: 5.months.ago - 1.day)
    assert_enqueued_with(job: MatchShowJob, args: [show.id, {refresh: true}]) { RefreshShowsJob.perform_now }
  end

  test "details are forgotten after six months, but not which show it is" do
    show = lost
    show.update_columns(tmdb_looked_at: 6.months.ago - 1.day)
    Setting.current.update!(tmdb_key: nil)
    perform_enqueued_jobs { RefreshShowsJob.perform_now }
    show = Show.find(show.id)
    assert_equal ["found", "4607", "Lost", nil], show.values_at(:tmdb_match, :tmdb_id, :title, :tmdb)
    assert_nil show.seasons.sole.tmdb
    assert_not show.poster.attached?
    assert_includes Show.to_look_up, show
  end
end
