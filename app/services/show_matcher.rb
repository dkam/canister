# Finds out from TMDB which show this is, and gets its details with those of its seasons
# and episodes. As with films, it only settles on one that it can be sure of. Few folders
# say which year a show is from, so what counts besides the title is whether TMDB has the
# same episodes. Otherwise the show keeps a few guesses for somebody to pick from.
class ShowMatcher
  # Shows to ask about, which is a request for each
  GUESSES = 5
  # Those with another name can still have this one among their other titles
  OTHERS = 2
  # The share of the episodes here that TMDB has to have
  EPISODES_THERE = 0.8
  # How long the files are, as a share of what TMDB says. Adverts make a difference.
  LENGTHS = 0.5..1.6

  COUNTRIES = {"US" => "US", "USA" => "US", "UK" => "GB", "AU" => "AU", "NZ" => "NZ"}.freeze
  COUNTRY = /\A(.+?)\s+\(?(#{COUNTRIES.keys.join("|")})\)?\z/
  YEAR = /\A(.+?)\s+[\[(]?((?:19|20)\d{2})[\])]?\z/
  # What a folder can say after the title: "Season 1-2", "(TV Mini Series", "Complete"
  TAIL = /\s+(?:\(TV\b.*|\(?(?:the )?complete(?: (?:seasons?|series).*)?\)?|\(?(?:seasons?|series|S)\s?\d.*)\z/i
  UNTITLED = /\A\s*(?:(?:episode|chapter|part)\s+)?\d*\s*\z/i

  Clues = Data.define(:title, :year, :country)
  Episode = Data.define(:season, :number, :title, :minutes)

  # The ways to read its title, the plainest first
  def self.clues(show)
    title, year = show.title, show.date&.year
    tidy = title.sub(TAIL, "").presence || title
    tidy, from = tidy.match(YEAR)&.captures || [tidy, nil]
    year_or = from&.to_i || year
    name, country = tidy.match(COUNTRY)&.captures
    [Clues.new(title, year, nil), Clues.new(tidy, year_or, nil), (Clues.new(name, year_or, COUNTRIES[country]) if name)].compact.uniq
  end

  # What the page needs to show one to pick, from a search or the show itself
  def self.guess(found)
    {"id" => found["id"].to_s, "title" => found["name"].to_s, "year" => Show.tmdb_date(found["first_air_date"])&.year,
     "country" => found["origin_country"].to_a.first, "details" => found["overview"].to_s.truncate(200), "picture" => found["poster_path"]}
  end

  def initialize(show, client)
    @show = show
    @client = client
    @before = state
    # Episodes that arrive while TMDB is answering are looked up next time
    @started = Time.current
    @found = []
  end

  # Saves what it finds on the show
  def match
    match = @show.tmdb_match_picked? ? "picked" : "found"
    answer = by_id
    answer, match = by_name, "found" unless answer
    return settle { @show.match_tmdb(answer, match: match, looked_at: @started) } if answer

    guesses = @found.uniq { |found| found["id"] }.first(GUESSES).map { |found| self.class.guess(found) }
    settle { @show.guess_tmdb(guesses.any? ? @reason || "title" : "nothing", guesses, looked_at: @started) }
  end

  private

  def state = @show.values_at(:tmdb_match, :tmdb_id)

  # Somebody may have picked a show, or removed one, while TMDB was answering
  def settle
    @show.reload
    yield if state == @before
  end

  # From the last time, a folder's name or a media server
  def by_id
    id = @show.tmdb_id
    [:tvdb_id, :imdb_id].each { |source| id ||= @client.find_show(@show[source], source) if @show[source] }
    @client.show(id, seasons: season_numbers) if id
  rescue Tmdb::NotFound
    nil
  end

  def by_name
    self.class.clues(@show).each do |clue|
      named, others = search(clue).partition { |result| same_name?(result, clue) }
      # There can be more of one name than there's time to ask about
      named = named.sort_by.with_index { |result, i| [near_year?(result, clue) ? 0 : 1, i] }
      shows = fetch(named.first(GUESSES))
      shows = fetch(others.first(OTHERS)).select { |show| same_name?(show, clue) } if shows.empty?
      show = only_fit(shows, clue)
      return show if show

      @found += shows + named + others
      @reason ||= reason(shows, clue) if shows.any?
    end
    nil
  end

  def search(clue)
    found = @client.search_shows(clue.title, year: clue.year)
    # The year in a name can be that of a later season
    found += @client.search_shows(clue.title) if clue.year && found.none? { |result| same_name?(result, clue) }
    found.uniq { |result| result["id"] }
  end

  def fetch(results)
    results.filter_map do |result|
      @client.show(result["id"], seasons: season_numbers)
    rescue Tmdb::NotFound
      nil
    end
  end

  # The only one that fits, starting with those there's most to say for
  def only_fit(shows, clue)
    fits = shows.select { |show| fits?(show, clue) }
    named = fits.select { |show| same_episode_names?(show) }
    exact = fits.select { |show| clue.year && year_of(show) == clue.year }
    [named, exact, fits].find(&:any?)&.then { |found| found.first if found.one? }
  end

  def fits?(show, clue)
    return false unless same_episodes?(show)
    return true if same_episode_names?(show)

    near_year?(show, clue) && same_lengths?(show) && (year_of(show) == clue.year || !other_episode_names?(show))
  end

  def reason(shows, clue)
    return "year" if shows.none? { |show| near_year?(show, clue) }
    return "episodes" if shows.none? { |show| same_episodes?(show) }

    shows.many? { |show| fits?(show, clue) } ? "several" : "names"
  end

  def same_name?(show, clue)
    return false if clue.country && !show["origin_country"].to_a.include?(clue.country)

    others = show.dig("alternative_titles", "results").to_a.map { |other| other["title"] }
    wanted = Tmdb.plain(clue.title)
    wanted.present? && [show["name"], show["original_name"], *others].any? { |name| Tmdb.plain(name) == wanted }
  end

  # Without a year to go by, any will do
  def near_year?(show, clue)
    year = year_of(show)
    clue.year.nil? || !!(year && (year - clue.year).abs <= 1)
  end

  def year_of(show) = Show.tmdb_date(show["first_air_date"])&.year

  def same_episodes?(show)
    numbers = episodes.map { |episode| [episode.season, episode.number] }.uniq
    there = theirs(show)
    numbers.any? && numbers.count { |number| there.key?(number) } >= numbers.size * EPISODES_THERE
  end

  def same_episode_names?(show)
    same, compared = compare_names(show)
    same >= 2 && same >= compared / 2.0
  end

  def other_episode_names?(show)
    same, compared = compare_names(show)
    compared >= 3 && same < compared / 4.0
  end

  # How many of the episodes' names are TMDB's as well, out of those worth comparing. A
  # file's can have more in it.
  def compare_names(show)
    there = theirs(show)
    compared = episodes.filter_map do |episode|
      names = [episode.title, there.dig([episode.season, episode.number], "name")]
      next if names.any? { |name| name.to_s.match?(UNTITLED) }

      names.map { |name| Tmdb.plain(name) }
    end
    compared = compared.select { |ours, theirs| ours.present? && theirs.size >= 3 }.uniq
    [compared.count { |ours, theirs| ours.include?(theirs) }, compared.size]
  end

  # Tells a series of shorts from the full show. TMDB doesn't always know.
  def same_lengths?(show)
    there = theirs(show)
    shares = episodes.filter_map do |episode|
      runtime = there.dig([episode.season, episode.number], "runtime").to_i
      episode.minutes / runtime if episode.minutes && runtime.positive?
    end
    shares.empty? || LENGTHS.cover?(shares.sort[shares.size / 2])
  end

  # TMDB's episodes, by season and number
  def theirs(show)
    @theirs ||= {}.compare_by_identity
    @theirs[show] ||= season_numbers.flat_map { |season|
      show.dig("season/#{season}", "episodes").to_a.map { |episode| [[season, episode["episode_number"]], episode] }
    }.to_h
  end

  # The specials are numbered differently everywhere, so say nothing
  def episodes
    @episodes ||= @show.episodes.where("seasons.number > 0").where.not(episode_number: nil)
      .pluck("seasons.number", :episode_number, :title, :parsed_title, :duration)
      .map { |season, number, title, parsed, duration| Episode.new(season, number, title.presence || parsed, duration && duration / 60.0) }
  end

  def season_numbers = @season_numbers ||= @show.season_numbers
end
