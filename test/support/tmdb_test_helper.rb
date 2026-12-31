# Answers as TMDB does, for films and shows made up of only what a test is about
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

  # seasons: the names of the episodes in each, as {1 => ["Pilot", "Deer"]}
  def series(id, title, date, seasons, country: "US", others: [], minutes: 45, **more)
    {id: id, name: title, original_name: title, first_air_date: date, origin_country: [country], overview: "About #{title}.",
     genres: [{id: 1, name: "Drama"}], created_by: [{name: "J. J. Abrams"}], poster_path: "/poster#{id}.jpg", backdrop_path: "/backdrop#{id}.jpg",
     alternative_titles: {results: others.map { |other| {title: other} }}, content_ratings: {results: [{iso_3166_1: "US", rating: "TV-14"}]},
     aggregate_credits: {cast: [{name: "Matthew Fox", order: 0, profile_path: "/fox.jpg", roles: [{character: "Jack"}]}]},
     **seasons.to_h { |number, names|
       episodes = names.map.with_index(1) { |name, i| {episode_number: i, name: name, overview: "About #{name}.", air_date: "2004-09-#{20 + i}", runtime: minutes} }
       [:"season/#{number}", {name: "Season #{number}", overview: "About season #{number}.", episodes: episodes}]
     }, **more}
  end

  # The search finds all of them, whatever was asked for
  def stub_shows(*shows)
    results = shows.map { |show| show.slice(:id, :name, :original_name, :first_air_date, :origin_country, :overview, :poster_path) }
    stub_request(:get, %r{\A#{API}/search/tv}).to_return_json(body: {results: results})
    shows.each { |show| stub_request(:get, %r{\A#{API}/tv/#{show[:id]}\?}).to_return_json(body: show) }
    stub_request(:get, %r{\Ahttps://image\.tmdb\.org/t/p/}).to_return(body: JPEG)
  end

  # Files them as a scan would
  def show_of(*paths, minutes: 42)
    @tv ||= Library.create!(name: "TV Shows", kind: "local", path: Dir.mktmpdir)
    filer = EpisodeFiler.new(@tv)
    paths.map { |path| Video.create!(path: path, library: @tv, duration: minutes * 60).tap { |video| filer.file(video, path) } }.last.show
  end

  def match_show(show)
    MatchShowJob.perform_now(show.id)
    show.reload
  end

  # The show, found and with its pictures
  def lost
    connect_tmdb
    stub_shows(series(4607, "LOST", "2004-09-22", {1 => ["Pilot (1)", "Tabula Rasa"]}))
    match_show(show_of("Lost/Season 1/Lost.S01E01.mkv", "Lost/Season 1/Lost.S01E02.Rasa.mkv")).tap { |show| FetchShowPicturesJob.perform_now(show.id) }.reload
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
