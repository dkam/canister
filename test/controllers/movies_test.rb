require "test_helper"
require "support/tmdb_test_helper"

class MoviesTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include TmdbTestHelper

  test "the Movies page is a wall of posters once a film has been found" do
    video_of("Heat (1995).mkv")
    get movies_path
    assert_select "aside" # as it is without TMDB
    assert_select "[id^=poster_]", 0

    video = princess_bride
    get movies_path
    assert_response :success
    assert_select "a#poster_#{video.id}" do
      assert_select "h3", "The Princess Bride"
      assert_select "p", "1987"
      assert_select "img[src*='/poster.jpg']"
    end
    assert_select "[id^=poster_]", 2
  end

  test "posters can be searched, filtered and sorted by year" do
    princess_bride
    old = video_of("Metropolis (1927).mkv", date: "1927-01-10")
    new = video_of("1917 (2019).mkv", date: "2019-12-25")
    get movies_path(sort: "date", direction: "asc")
    assert_equal ["Metropolis (1927)", "The Princess Bride", "1917 (2019)"], css_select("[id^=poster_] h3").map(&:text)
    get movies_path(q: "metropolis")
    assert_equal ["poster_#{old.id}"], css_select("[id^=poster_]").map { |card| card["id"] }
    get movies_path(rating: 100)
    assert_select "p", "No movies found."
    assert new
  end

  test "a film's page has what TMDB says, and the player" do
    video = princess_bride
    robin = Person.create!(name: "robin wright")
    get video_path(video)
    assert_response :success
    assert_select "h1", "The Princess Bride"
    assert_select "p", /1987 · 1h 38m · PG · Adventure/
    assert_select "p", "Directed by Rob Reiner"
    assert_select "p", "About The Princess Bride."
    assert_select "button", "Play"
    assert_select "#video-player"
    assert_select "img[src='https://image.tmdb.org/t/p/w185/robin.jpg'][referrerpolicy=no-referrer]"
    assert_select "a[href='#{person_path(robin)}']", "In your people"
    assert_select "#markers"
    assert_select "#people-picker"
  end

  test "only a person who can't be mistaken is linked in the cast" do
    video = princess_bride
    2.times { Person.create!(name: "Robin Wright") }
    get video_path(video)
    assert_select "a", text: "In your people", count: 0
    video.people << Person.last
    get video_path(video)
    assert_select "a[href='#{person_path(Person.last)}']", "In your people"
  end

  test "a film's page offers to carry on" do
    video = princess_bride
    User.first.watch_of(video).reached(2472)
    get video_path(video)
    assert_select "button", "Resume from 41:12"
    assert_select "button", "Start again"
  end

  test "TMDB's words can't add anything to the page" do
    connect_tmdb
    nasty = "<script>alert(1)</script>"
    stub_tmdb(film(5, "Nasty", "2001-01-01", 98, overview: nasty, credits: {cast: [{name: nasty, character: nasty, profile_path: "x\" onerror=\""}], crew: []}))
    video = match(video_of("Nasty (2001).mkv"))
    get video_path(video)
    assert_response :success
    assert_not_includes response.body, nasty
    assert_not_includes response.body, "onerror"
  end

  test "marks a film as watched, and as not" do
    video = princess_bride
    post video_watched_path(video)
    assert_redirected_to video_path(video)
    assert_equal 1, User.first.watch_of(video).play_count
    get video_path(video)
    assert_select "button", "Mark unwatched"
    delete video_watched_path(video)
    assert_empty User.first.watches
  end

  test "lists other cuts of the same film" do
    video = princess_bride
    other = video_of("Princess Bride, The/pb-extended.mkv")
    other.match_movie(video.movie)
    get video_path(video)
    assert_select "a[href='#{video_path(other)}']"
  end

  test "typing the title that's shown doesn't change it, and clearing it goes back to TMDB's" do
    video = princess_bride
    patch video_path(video), params: {video: {title: "Mine"}}, as: :json
    assert_equal "Mine", response.parsed_body["title_display"]
    patch video_path(video), params: {video: {title: ""}}, as: :json
    assert_equal "The Princess Bride", response.parsed_body["title_display"]
  end

  test "the films that need matching are listed, and picking one is enough" do
    connect_tmdb
    princess_bride
    stub_tmdb(film(8202, "Æon Flux", "2005-11-30", 93))
    video = match(video_of("Aeon Flux - The Movie (2005 - 1080p BluRay).mp4", minutes: 93))

    get movies_path
    assert_select "a[href='#{movies_matching_path}']", "1 needs matching"
    get movies_matching_path
    assert_select "h2", "Aeon Flux - The Movie (2005)"
    assert_select "p", /title isn’t quite the same\. It runs for 1:33:00\./
    assert_select "li", /Æon Flux\s+2005 · 1h 33m · Rob Reiner/

    patch video_movie_path(video), params: {tmdb_id: "8202", from: "matching"}
    assert_redirected_to movies_matching_path
    assert video.reload.movie_match_picked?
    assert_equal "Æon Flux (2005)", video.display_title
    follow_redirect!
    assert_select "p", /Nothing needs matching/
  end

  test "a film to match says which file it is" do
    connect_tmdb
    stub_tmdb
    video = match(video_of("Dredd 2012/KINGDOM_RG.mkv", minutes: 0.4))
    get movies_matching_path
    assert_select "p", "Movies: Dredd 2012/KINGDOM_RG.mkv"
    assert_select "p", /It runs for 0:00:24\./
    get video_movie_path(video)
    assert_select "p", "Movies: Dredd 2012/KINGDOM_RG.mkv"
  end

  test "a video on the list that isn't a film leaves it" do
    connect_tmdb
    stub_tmdb
    video = match(video_of("Holiday (1999).mkv"))
    patch video_kind_path(video), params: {kind: "other", from: "matching"}
    assert_redirected_to movies_matching_path
    assert_empty Video.needing_a_pick
  end

  test "searches TMDB for a film to pick, and a wrong one can be removed" do
    video = princess_bride
    get video_movie_path(video)
    assert_select "input[name=q][value=?]", "The Princess Bride 1987"

    stub_tmdb(film(5, "Heat", "1995-12-15", 170))
    get video_movie_path(video, q: "Heat 1995")
    assert_requested :get, "#{TmdbTestHelper::API}/search/movie", query: {query: "Heat", year: 1995, include_adult: false, api_key: TmdbTestHelper::KEY}
    assert_select "li", /Heat\s+1995/

    delete video_movie_path(video)
    assert_equal ["removed", nil], video.reload.values_at(:movie_match, :movie_id)
    get video_path(video)
    assert_select "a", "Which film is this?"
  end

  test "says so when TMDB can't be reached" do
    video = princess_bride
    stub_request(:get, %r{/search/movie}).to_timeout
    get video_movie_path(video, q: "Heat")
    assert_redirected_to video_path(video)
    follow_redirect!
    assert_select "div", /TMDB didn’t answer/
  end

  test "only a number is taken for a TMDB id" do
    video = princess_bride
    patch video_movie_path(video), params: {tmdb_id: "../account"}
    assert_equal "2493", video.reload.movie.tmdb_id
  end

  test "without a key there's nothing to pick from" do
    video = video_of("Heat (1995).mkv")
    get video_movie_path(video)
    assert_redirected_to settings_path
    get video_path(video)
    assert_select "a", text: "Which film is this?", count: 0
  end
end
