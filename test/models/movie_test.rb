require "test_helper"
require "support/tmdb_test_helper"

class MovieTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include TmdbTestHelper

  test "a film's title and details are shown, but never instead of what somebody typed" do
    video = princess_bride
    assert_equal ["The Princess Bride (1987)", "The Princess Bride", "About The Princess Bride.", Date.new(1987, 9, 25)],
      [video.display_title, video.film_title, video.film_details, video.release_date]
    assert_nil video.title
    assert_nil video.details

    video.update!(title: "As You Wish", details: "Mine", date: "2000-01-01")
    assert_equal ["As You Wish", "As You Wish", "Mine", 2000], [video.display_title, video.film_title, video.film_details, video.release_date.year]
  end

  test "a search finds a film by the title TMDB has" do
    connect_tmdb
    stub_tmdb(film(9, "Le Fabuleux Destin", "2001-04-25", 98, others: ["Amelie"]))
    video = match(video_of("Amelie (2001).mkv"))
    assert_includes Video.full_search("fabuleux"), video
  end

  test "nothing is asked without a key" do
    video = video_of("The Princess Bride (1987).mkv")
    assert_no_enqueued_jobs(only: MatchMovieJob) { Video.look_for_movies }
    assert_nil match(video).movie_match
    assert_not_requested :get, /themoviedb/
  end

  test "a film is looked for once its length is known" do
    connect_tmdb
    video = nil
    assert_no_enqueued_jobs(only: MatchMovieJob) { video = video_of("Heat (1995).mkv", minutes: nil) }
    assert_enqueued_with(job: MatchMovieJob, args: [video.id]) { video.update!(duration: 6000) }
    assert_no_enqueued_jobs(only: MatchMovieJob) { video.update!(rating: 80) }
  end

  test "only films are looked for" do
    connect_tmdb
    assert_no_enqueued_jobs(only: MatchMovieJob) { video_of("Music Videos/Moby - Porcelain.mp4") }
  end

  test "a video that isn't a film any more loses its details" do
    video = princess_bride
    video.choose_kind("other")
    assert_equal [nil, nil], video.reload.values_at(:movie_id, :movie_match)
    assert_equal "The Princess Bride (1987)", video.display_title # from the file again
  end

  test "the same happens when its library changes type" do
    video = princess_bride
    video.library.update!(default_video_kind: "other")
    assert_equal ["other", nil, nil], video.reload.values_at(:kind, :movie_id, :movie_match)
  end

  test "a film that was removed isn't found again" do
    video = princess_bride
    video.remove_movie
    assert_no_enqueued_jobs(only: MatchMovieJob) { Video.look_for_movies }
    assert match(video).movie_match_removed?
  end

  test "its pictures are kept here" do
    movie = princess_bride.movie
    assert movie.poster.attached? && movie.backdrop.attached?
    assert_requested :get, "https://image.tmdb.org/t/p/w500/poster2493.jpg"
    assert_requested :get, "https://image.tmdb.org/t/p/w1280/backdrop2493.jpg"
  end

  test "a picture's address can only lead to TMDB's pictures" do
    assert_nil Tmdb::Client.image_url("/../../3/account", "w500")
    assert_nil Tmdb::Client.image_url("@evil.example/x.jpg", "w500")
    assert_nil Tmdb::Client.image_url(nil, "w500")
  end

  test "anything that isn't a picture is left out" do
    video = princess_bride
    stub_request(:get, %r{image\.tmdb\.org}).to_return(body: "<html></html>")
    FetchMoviePicturesJob.perform_now(video.movie_id)
    assert_not video.movie.reload.poster.attached?
  end

  test "details are fetched again before they're too old to keep" do
    movie = princess_bride.movie
    movie.update!(fetched_at: 5.months.ago - 1.day)
    stub_tmdb(film(2493, "The Princess Bride!", "1987-09-25", 98))
    RefreshMoviesJob.perform_now
    assert_equal "The Princess Bride!", movie.reload.title
    assert_equal "The Princess Bride! (1987)", movie.videos.first.display_title
    assert_operator movie.fetched_at, :>, 1.minute.ago
  end

  test "they're forgotten after six months, but not which film it is" do
    video = princess_bride
    video.movie.update!(fetched_at: 6.months.ago - 1.day)
    Setting.current.update!(tmdb_key: nil)
    perform_enqueued_jobs { RefreshMoviesJob.perform_now }

    movie = video.reload.movie
    assert_equal ["2493", nil, nil, []], movie.values_at(:tmdb_id, :title, :details, :cast)
    assert_not movie.poster.attached?
    assert_nil video.known_movie
    assert_equal "The Princess Bride (1987)", video.display_title
  end

  test "guesses are made again when they're old" do
    connect_tmdb
    stub_tmdb(film(1, "Something", "2001-01-01", 98))
    video = match(video_of("Other (2005).mkv"))
    video.update_columns(movie_looked_at: 5.months.ago - 1.day)
    assert_enqueued_with(job: MatchMovieJob, args: [video.id]) { RefreshMoviesJob.perform_now }
    assert_nil video.reload.movie_guesses
  end

  test "a long key goes in a header and a short one in the address, and neither in an error" do
    stub_request(:get, %r{/authentication}).to_timeout
    ["a" * 32, "eyJ#{"b" * 200}"].each do |key|
      error = assert_raises(Tmdb::Error) { Tmdb::Client.new(key).check }
      assert_not_includes error.message, key
    end
    assert_requested(:get, "#{TmdbTestHelper::API}/authentication", headers: {"Authorization" => "Bearer eyJ#{"b" * 200}"})
  end
end
