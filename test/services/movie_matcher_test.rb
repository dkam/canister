require "test_helper"
require "support/tmdb_test_helper"

class MovieMatcherTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include TmdbTestHelper

  setup { connect_tmdb }

  test "settles on a film when the title, year and length all fit" do
    stub_tmdb(film(2493, "The Princess Bride", "1987-09-25", 98), film(5, "Princess", "1987-01-01", 98))
    video = match(video_of("The Princess Bride 1987 1080p WEB-DL.mkv"))

    assert video.movie_match_found?
    assert_equal ["2493", "The Princess Bride", 98, "PG", ["Rob Reiner"], ["Adventure"]],
      video.movie.values_at(:tmdb_id, :title, :runtime, :certificate, :directors, :genres)
    assert_equal [{"name" => "Robin Wright", "role" => "Buttercup", "picture" => "/robin.jpg"}], video.movie.cast
    assert_not_requested :get, %r{/movie/5\?}
  end

  test "asks for the title and year, and sends nothing about the file" do
    stub_tmdb
    match(video_of("Total.Recall.1990.1080p.BluRay.x264-GRP.mkv", minutes: 113))
    assert_requested :get, "#{TmdbTestHelper::API}/search/movie",
      query: {query: "Total Recall", year: 1990, include_adult: false, api_key: TmdbTestHelper::KEY}
  end

  test "small differences in a title don't matter" do
    {"Wreck.it.Ralph.2012.1080p.mkv" => "Wreck-It Ralph", "Thor.Love.and.Thunder.2012.1080p.mkv" => "Thor: Love & Thunder",
     "Amelie (2012).mkv" => "Amélie", "World's End (2012).mkv" => "The World’s End"}.each_with_index do |(path, title), i|
      stub_tmdb(film(i + 1, title, "2012-10-01", 98))
      assert match(video_of(path)).movie_match_found?, "#{path} should be #{title}"
    end
  end

  test "keeps what somebody chose while TMDB was answering" do
    stub_tmdb(film(9, "Tombstone", "1993-12-25", 98))
    video = video_of("Tombstone (1993).mkv")
    stub_request(:get, %r{/movie/9\?}).to_return do
      Video.find(video.id).remove_movie
      {body: film(9, "Tombstone", "1993-12-25", 98).to_json}
    end
    assert match(video).movie_match_removed?
    assert_nil video.movie
  end

  test "goes by any title that a film has had" do
    stub_tmdb(film(9, "Le Fabuleux Destin", "2001-04-25", 98, others: ["Amelie"]))
    assert match(video_of("Amelie (2001).mkv")).movie_match_found?
  end

  test "titles in another alphabet have to be the same" do
    stub_tmdb(film(9, "七人の侍", "1954-04-26", 98))
    assert match(video_of("七人の侍 (1954).mkv")).movie_match_found?
    assert match(video_of("羅生門 (1954).mkv")).movie_match_unsure?
  end

  test "isn't sure when something doesn't fit, and says what" do
    aeon = film(8202, "Æon Flux", "2005-11-30", 93)
    {["Aeon Flux - The Movie (2005 - 1080p BluRay).mp4", 93] => "title", ["Aeon Flux (2005).mkv", 45] => "length",
     ["Aeon Flux (1995).mkv", 93] => "year", ["Aeon Flux 1080p.mkv", 93] => "no_year"}.each do |(path, minutes), reason|
      stub_tmdb(aeon)
      video = match(video_of(path, minutes: minutes))
      assert video.movie_match_unsure?, path
      assert_nil video.movie
      assert_equal reason, video.movie_guesses["reason"], path
      assert_equal [{"id" => "8202", "title" => "Æon Flux", "year" => 2005, "minutes" => 93, "directors" => "Rob Reiner", "picture" => "/poster8202.jpg"}],
        video.movie_guesses["films"]
    end
  end

  test "isn't sure when two films fit" do
    stub_tmdb(film(1, "The Swan", "2023-01-01", 98), film(2, "Swan", "2023-05-01", 98))
    video = match(video_of("The Swan (2023).mkv"))
    assert_equal ["unsure", "several"], [video.movie_match, video.movie_guesses["reason"]]
  end

  test "prefers the film from exactly that year" do
    stub_tmdb(film(1, "The Swan", "2022-01-01", 98), film(2, "The Swan", "2023-05-01", 98))
    assert_equal "2", match(video_of("The Swan (2023).mkv")).movie.tmdb_id
  end

  test "another cut can be longer, if the name says it's one" do
    stub_tmdb(film(64635, "Total Recall", "2012-08-02", 118))
    cut = match(video_of("Total.Recall.2012.Directors.Cut.1080p.x265/Total Recall (2012).mkv", minutes: 130))
    assert cut.movie_match_found?
    assert_equal "Total Recall (2012) Director's Cut", cut.display_title
    assert match(video_of("Total Recall (2012).mkv", minutes: 130)).movie_match_unsure?
  end

  test "looks without the year if there's nothing from then" do
    stub_tmdb(film(7, "Heat", "1995-12-15", 98))
    stub_request(:get, %r{/search/movie.*year=1996}).to_return_json(body: {results: []})
    assert match(video_of("Heat.1996.1080p.mkv")).movie_match_found?
  end

  test "says when there's nothing like it" do
    stub_tmdb
    video = match(video_of("Holiday (1999).mkv"))
    assert_equal ["nothing", "nothing"], [video.movie_match, video.movie_guesses["reason"]]
  end

  test "a title that somebody typed is what it looks for" do
    stub_tmdb(film(8202, "Æon Flux", "2005-11-30", 98))
    assert match(video_of("aflx.mkv", title: "Aeon Flux (2005)")).movie_match_found?
    assert match(video_of("aflx2.mkv", title: "Aeon Flux", date: "2005-12-01")).movie_match_found?
  end
end
