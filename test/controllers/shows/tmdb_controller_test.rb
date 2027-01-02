require "test_helper"
require "support/tmdb_test_helper"

class Shows::TmdbControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include TmdbTestHelper

  setup { MediaItem.destroy_all }

  test "the TV page is a wall of posters once a show has been found" do
    show_of("Suits/Suits.S01E01.mkv")
    get tv_path
    assert_select "aside" # as it is without TMDB

    show = lost
    loose = video_of("TV/Special.mkv", kind: "tv", kind_chosen: true)
    get tv_path
    assert_response :success
    assert_select "h1", "TV"
    assert_select "a#poster_show_#{show.id}[href='#{show_path(show)}']" do
      assert_select "h3", "LOST"
      assert_select "p", "2004 · 1 season"
      assert_select "img[src*='/poster.jpg']"
    end
    assert_select "a#poster_#{loose.id}"
    get tv_path(sort: "date", direction: "desc", q: "lost")
    assert_equal ["LOST"], css_select("[id^=poster_] h3").map(&:text)
    get tv_path(rating: 100)
    assert_select "p", "No shows found."
  end

  test "a show's page has what TMDB says" do
    show = lost
    get show_path(show)
    assert_response :success
    assert_select "h1", "LOST"
    assert_select "p", "2004 · 1 season · 2 episodes · TV-14 · Drama"
    assert_select "p", "Created by J. J. Abrams"
    assert_select "p", "About LOST."
    assert_select "p", "About season 1."
    assert_select "ol > li", text: /Tabula Rasa.*About Tabula Rasa\./m
    assert_select "#cast"
    assert_select "a[href='#{show_tmdb_path(show)}']", "Wrong show?"
    get video_path(show.episodes.first)
    assert_response :success
    assert_select "p", /About /
  end

  test "TMDB's words can't add anything to the page" do
    connect_tmdb
    nasty = "<script>alert(1)</script>"
    stub_shows(series(1, "Lost", "2004-09-22", {1 => [nasty]}, overview: nasty, created_by: [{name: nasty}]))
    get show_path(match_show(show_of("Lost/Lost.S01E01.mkv")))
    assert_response :success
    assert_not_includes response.body, nasty
  end

  test "the shows that need matching are listed, and picking one is enough" do
    lost
    stub_shows(series(1, "Ghosts", "2019-04-15", {1 => %w[A]}), series(2, "Ghosts", "2021-10-07", {1 => %w[B]}))
    show = match_show(show_of("Ghosts/Ghosts.S01E01.mkv"))
    get tv_path
    assert_select "a[href='#{shows_matching_path}']", "1 needs matching"
    get shows_matching_path
    assert_select "h2", "Ghosts"
    assert_select "p", "TV Shows: Ghosts/Ghosts.S01E01.mkv"
    assert_select "p", "More than one show fits."
    assert_select "li", 2 + css_select("nav li, header li").size

    patch show_tmdb_path(show), params: {tmdb_id: "2", from: "matching"}
    assert_redirected_to shows_matching_path
    assert_equal ["picked", "2", "B"], [*show.reload.values_at(:tmdb_match, :tmdb_id), show.episodes.sole.display_title]
    follow_redirect!
    assert_select "p", /Nothing needs matching/
  end

  test "a show can be left as it is" do
    connect_tmdb
    stub_shows
    show = match_show(show_of("Ghosts/Ghosts.S01E01.mkv"))
    delete show_tmdb_path(show), params: {from: "matching"}
    assert_redirected_to shows_matching_path
    assert_empty Show.needing_a_pick
  end

  test "searches TMDB for a show to pick, and a wrong one can be removed" do
    show = lost
    get show_tmdb_path(show, q: "Shogun 2024")
    assert_requested :get, "#{API}/search/tv", query: {query: "Shogun", first_air_date_year: 2024, include_adult: false, api_key: KEY}
    assert_select "li", /LOST\s+2004 · US/
    patch show_tmdb_path(show), params: {tmdb_id: "../account"}
    assert_equal "4607", show.reload.tmdb_id
    delete show_tmdb_path(show)
    assert_redirected_to show_path(show)
    follow_redirect!
    assert_select "a", "Which show is this?"
  end

  test "finds a show by its id or its link" do
    show = lost
    stub_shows
    stub_request(:get, %r{/tv/99\?}).to_return_json(body: series(99, "Found", "2011-06-23", {}))
    stub_request(:get, %r{/tv/404\?}).to_return_json(status: 404, body: {})
    stub_request(:get, %r{/find/tt1632701\?}).to_return_json(body: {tv_results: [{id: 99}]})

    ["https://www.themoviedb.org/tv/99-found/season/3?language=en", "tt1632701", "https://www.imdb.com/title/tt1632701/"].each do |query|
      get show_tmdb_path(show, q: query)
      assert_select "input[name=tmdb_id][value='99']", 1, query
    end
    assert_not_requested :get, %r{/search/tv.*query=(?:http|tt)}

    stub_shows(series(24, "24", "2001-11-06", {}))
    stub_request(:get, %r{/tv/99\?}).to_return_json(body: series(99, "Found", "2011-06-23", {}))
    get show_tmdb_path(show, q: " 99 ")
    assert_equal %w[99 24], css_select("input[name=tmdb_id]").map { |field| field["value"] }

    stub_shows
    get show_tmdb_path(show, q: "404")
    assert_select "p", "TMDB has no show like that."
  end

  test "without a key there's nothing to pick from" do
    show = show_of("Lost/Lost.S01E01.mkv")
    get show_tmdb_path(show)
    assert_redirected_to settings_path
    get show_path(show)
    assert_select "a", text: "Which show is this?", count: 0
  end
end
