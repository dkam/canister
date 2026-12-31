require "test_helper"
require "support/tmdb_test_helper"

class ShowMatcherTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include TmdbTestHelper

  setup { connect_tmdb }

  test "settles on the only show with that title and the same episodes" do
    stub_shows(series(1, "Suits", "2011-06-23", {1 => %w[Pilot Errors]}), series(2, "Suits LA", "2025-02-23", {1 => %w[Seven Old]}))
    show = match_show(show_of("Suits/Suits.S01E01.mkv", "Suits/Suits.S01E02.mkv"))
    assert_equal ["found", "1"], [show.tmdb_match, show.tmdb_id]
    assert_requested :get, "#{API}/search/tv", query: {query: "Suits", include_adult: false, api_key: KEY}
    assert_requested :get, "#{API}/tv/1", query: {append_to_response: "alternative_titles,content_ratings,aggregate_credits,season/1", api_key: KEY}
    assert_not_requested :get, %r{/tv/2\?}
  end

  test "reads the year, the country and the rest of a folder's name" do
    {
      "Young Sherlock 2026/Young.Sherlock.2026.S01E01.mkv" => series(1, "Young Sherlock", "2026-03-04", {1 => %w[One]}),
      "Top of the Lake (2013) Season 1-2 S01-S02 (1080p)/Season 1/Top of the Lake (2013) - S01E01 - Episode 1.mkv" => series(2, "Top of the Lake", "2013-03-18", {1 => %w[Paradise]}),
      "The Hack (TV Mini Series 2025)/The Hack 2025 S01E01 720p.mkv" => series(3, "The Hack", "2025-09-24", {1 => %w[One]}),
      "Shogun/Season 1/Shogun.2024.S01E01.mkv" => series(4, "Shōgun", "2024-02-27", {1 => %w[Anjin]})
    }.each do |path, found|
      stub_shows(found)
      assert_equal found[:name], match_show(show_of(path)).title, path
    end
  end

  test "a country in the name tells two shows apart" do
    stub_shows(series(1, "The Office", "2005-03-24", {1 => %w[Pilot Diversity]}), series(2, "The Office", "2001-07-09", {1 => ["Downsize", "Work Experience"]}, country: "GB"))
    show = match_show(show_of("Office/The Office UK S01E01 Downsize.mkv", "Office/The Office UK S01E02 Work Experience.mkv"))
    assert_equal ["2", "The Office", "The Office UK"], [show.tmdb_id, show.title, show.former_title]
    assert_nil Show.matching(title: "The Office"), "it's not the one from the US"
    assert_equal show, Show.matching(title: "The Office UK")
  end

  test "the episodes tell two shows with the same title apart" do
    stub_shows(series(1, "Rake", "2014-01-23", {1 => %w[A B]}), series(2, "Rake", "2010-11-04", {1 => %w[A B], 2 => %w[C]}))
    assert_equal "2", match_show(show_of("Rake/Rake.S01E01.mkv", "Rake/Rake.S01E02.mkv", "Rake/Rake.S02E01.mkv")).tmdb_id

    stub_shows(series(3, "Ghosts", "2019-04-15", {1 => ["Who Do You Think", "Gorilla War"]}), series(4, "Ghosts", "2021-10-07", {1 => %w[Pilot Hello]}))
    assert_equal "3", match_show(show_of("Ghosts/Ghosts.S01E01.Who.Do.You.Think.mkv", "Ghosts/Ghosts.S01E02.Gorilla.War.mkv")).tmdb_id
  end

  test "isn't sure when something doesn't fit, and says what" do
    {
      ["Aa/Aa.S01E01.mkv"] => [[series(1, "Aa", "2001-01-01", {1 => %w[X]}), series(2, "Aa", "2011-01-01", {1 => %w[Y]})], "several"],
      ["Bb/Bb.S03E01.mkv"] => [[series(1, "Bb", "2001-01-01", {1 => %w[X]})], "episodes"],
      ["Cc (1990)/Season 1/Cc.S01E01.mkv"] => [[series(1, "Cc", "2001-01-01", {1 => %w[X]})], "year"],
      ["Dd/Dd.S01E01.Red.mkv", "Dd/Dd.S01E02.Green.mkv", "Dd/Dd.S01E03.Blue.mkv"] => [[series(1, "Dd", "2001-01-01", {1 => %w[North South East]})], "names"],
      ["Ee/Ee.S01E01.mkv"] => [[series(1, "Something Else", "2001-01-01", {1 => %w[X]})], "title"],
      ["Ff/Ff.S01E01.mkv"] => [[], "nothing"]
    }.each do |paths, (shows, reason)|
      stub_shows(*shows)
      show = match_show(show_of(*paths))
      assert_equal [shows.any? ? "unsure" : "nothing", reason, shows.size, nil],
        [show.tmdb_match, show.tmdb_guesses["reason"], show.tmdb_guesses["shows"].size, show.tmdb], paths.first
    end
  end

  test "an id from a folder or a server settles it" do
    stub_shows(series(9, "Something Else", "2001-01-01", {1 => %w[X]}))
    stub_request(:get, %r{/find/73739\?.*external_source=tvdb_id}).to_return_json(body: {tv_results: [{id: 9}]})
    show = match_show(show_of("Lost [tvdbid-73739]/Season 1/S01E01.mkv"))
    assert_equal ["found", "9"], [show.tmdb_match, show.tmdb_id]
    assert_not_requested :get, %r{/search/tv}
  end

  test "keeps what somebody chose while TMDB was answering" do
    found = series(1, "Suits", "2011-06-23", {1 => %w[Pilot]})
    stub_shows(found)
    show = show_of("Suits/Suits.S01E01.mkv")
    stub_request(:get, %r{/tv/1\?}).to_return do
      Show.find(show.id).remove_tmdb
      {body: found.to_json}
    end
    assert match_show(show).tmdb_match_removed?
  end

  test "asks for at most twenty things at once" do
    stub_request(:get, %r{/tv/1\?}).to_return { |request|
      {body: request.uri.query_values["append_to_response"].split(",").to_h { |name| [name, {episodes: []}] }.to_json}
    }
    answer = Setting.current.tmdb.show(1, seasons: 1..30)
    assert_requested :get, %r{/tv/1\?}, times: 2
    assert (1..30).all? { |season| answer.key?("season/#{season}") }
    assert_raises(Tmdb::NotFound) { Setting.current.tmdb.show("../account") }
  end
end
