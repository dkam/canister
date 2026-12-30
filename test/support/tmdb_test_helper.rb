# Answers as TMDB does, for films made up of only what a test is about
module TmdbTestHelper
  KEY = "0123456789abcdef0123456789abcdef"
  API = "https://api.themoviedb.org/3"
  JPEG = "\xFF\xD8\xFF\xE0\x00\x10JFIF\x00".b

  def connect_tmdb = Setting.current.update!(tmdb_key: KEY)

  def film(id, title, date, runtime, others: [], **more)
    {id: id, title: title, original_title: title, release_date: date, runtime: runtime, overview: "About #{title}.",
     genres: [{id: 1, name: "Adventure"}], poster_path: "/poster#{id}.jpg", backdrop_path: "/backdrop#{id}.jpg",
     alternative_titles: {titles: others.map { |other| {title: other} }},
     release_dates: {results: [{iso_3166_1: "US", release_dates: [{certification: ""}, {certification: "PG"}]}]},
     credits: {cast: [{name: "Robin Wright", character: "Buttercup", order: 0, profile_path: "/robin.jpg"}],
               crew: [{name: "Rob Reiner", job: "Director"}, {name: "Someone Else", job: "Editor"}]}, **more}
  end

  # The search finds all of them, whatever was asked for
  def stub_tmdb(*films)
    results = films.map { |film| film.slice(:id, :title, :original_title, :release_date) }
    stub_request(:get, %r{\A#{API}/search/movie}).to_return_json(body: {results: results})
    films.each { |film| stub_request(:get, %r{\A#{API}/movie/#{film[:id]}\?}).to_return_json(body: film) }
    stub_request(:get, %r{\Ahttps://image\.tmdb\.org/t/p/}).to_return(body: JPEG)
  end

  def video_of(path, minutes: 98, **more)
    @library ||= Library.create!(name: "Movies", kind: "local", path: Dir.mktmpdir)
    Video.create!(path: path, library: @library, duration: minutes && minutes * 60, **more)
  end

  def match(video)
    MatchMovieJob.perform_now(video.id)
    video.reload
  end

  # The film, found and with its pictures
  def princess_bride
    connect_tmdb
    stub_tmdb(film(2493, "The Princess Bride", "1987-09-25", 98))
    match(video_of("The Princess Bride 1987 1080p WEB-DL.mkv")).tap { |video| FetchMoviePicturesJob.perform_now(video.movie_id) }
  end
end
