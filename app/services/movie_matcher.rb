# Finds out from TMDB which film a video is. It only settles on one if the title, the year
# and the running time all fit, because a wrong poster is worse than none. Otherwise the
# video keeps a few guesses, and somebody picks from those on the "Needs matching" page.
class MovieMatcher
  # Films to ask about, which is a request for each
  GUESSES = 5
  # How far the running time can be out, in minutes or as a share of the film. TMDB's is
  # rounded, and a PAL disc plays 4% fast.
  MINUTES_OUT = 4
  SHARE_OUT = 0.06
  # Another cut can be a good deal longer than the one TMDB has
  LONGER_CUT = 0.35

  Clues = Data.define(:title, :year, :edition, :minutes)

  # What to look for. A title that somebody typed, or that a media server gave, says more
  # than the file's name does.
  def self.clues(video)
    file = FileTitle.read(video.path)
    title, year = file.title, file.year
    if video.title.present?
      title = video.title[/\A(.+?)\s*\((?:18|19|20)\d{2}\)/, 1] || video.title
      year = video.title[/\(((?:18|19|20)\d{2})\)/, 1]&.to_i || video.date&.year || year
    end
    Clues.new(title: title, year: year, edition: file.edition, minutes: video.duration && video.duration / 60.0)
  end

  def initialize(video, client)
    @video = video
    @client = client
    @clues = self.class.clues(video)
  end

  # Saves what it finds on the video
  def match
    results = search
    # Asks about the ones with the right name first, which is usually all it takes
    likely, others = results.partition { |result| same_title?(result) && near_year?(result) }
    films = fetch(likely)
    film = only_fit(films)
    return settle { @video.match_movie(Movie.from_tmdb(film)) } if film

    films += fetch(others.first(GUESSES - films.size))
    film = only_fit(films)
    return settle { @video.match_movie(Movie.from_tmdb(film)) } if film

    settle { @video.guess_movies(reason(films), films.map { |found| self.class.guess(found) }) }
  end

  # What the page needs to show one to pick
  def self.guess(film)
    directors = film.dig("credits", "crew").to_a.select { |person| person["job"] == "Director" }.map { |person| person["name"] }
    {"id" => film["id"].to_s, "title" => film["title"].to_s, "year" => Movie.date_in(film)&.year,
     "minutes" => film["runtime"].to_i.nonzero?, "directors" => directors.first(2).join(", "), "picture" => film["poster_path"]}
  end

  private

  # Somebody may have picked a film, or said it isn't one, while TMDB was answering
  def settle
    yield if @video.reload.needs_movie?
  end

  def search
    return [] if @clues.title.blank?

    found = @client.search(@clues.title, year: @clues.year)
    # The year in a name can be wrong
    found = @client.search(@clues.title) if found.empty? && @clues.year
    found
  end

  def fetch(results)
    results.first(GUESSES).filter_map do |result|
      @client.movie(result["id"])
    rescue Tmdb::NotFound
      nil
    end
  end

  # The only one that fits, or the only one from exactly that year
  def only_fit(films)
    fits = films.select { |film| same_title?(film) && near_year?(film) && same_length?(film) }
    exact = fits.select { |film| year_of(film) == @clues.year }
    [exact, fits].find(&:any?)&.then { |found| found.first if found.one? }
  end

  def reason(films)
    return "nothing" if films.empty?
    return "no_year" unless @clues.year

    named = films.select { |film| same_title?(film) }
    return "title" if named.empty?

    named = named.select { |film| near_year?(film) }
    return "year" if named.empty?

    named.any? { |film| same_length?(film) } ? "several" : "length"
  end

  def same_title?(film)
    others = film.dig("alternative_titles", "titles").to_a.map { |other| other["title"] }
    wanted = plain(@clues.title)
    wanted.present? && [film["title"], film["original_title"], *others].any? { |title| plain(title) == wanted }
  end

  # A film can open at a festival the year before it's released
  def near_year?(film)
    year = year_of(film)
    !!(year && @clues.year && (year - @clues.year).abs <= 1)
  end

  def same_length?(film)
    runtime = film["runtime"].to_i
    return false unless runtime.positive? && @clues.minutes

    out = @clues.minutes - runtime
    allowed = [MINUTES_OUT, runtime * SHARE_OUT].max
    out.between?(-allowed, @clues.edition ? [allowed, runtime * LONGER_CUT].max : allowed)
  end

  def year_of(film) = Movie.date_in(film)&.year

  # "The Good, the Bad & the Ugly" and "Good the Bad and the Ugly" are the same
  def plain(title)
    title = title.to_s.unicode_normalize(:nfkc).downcase
    plain = I18n.transliterate(title, replacement: "").gsub("&", " and ").sub(/\A\s*the /, "").gsub(/[^a-z0-9]/, "")
    # Nothing is left of a title in another alphabet
    title.match?(/[^\p{Latin}\p{Common}]/) ? title.gsub(/[^\p{L}\p{N}]/, "") : plain
  end
end
