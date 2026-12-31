module MoviesHelper
  # "1h 38m"
  def format_runtime(minutes)
    return unless minutes

    hours, minutes = minutes.to_i.divmod(60)
    [("#{hours}h" if hours.positive?), ("#{minutes}m" if minutes.positive? || hours.zero?)].compact.join(" ")
  end

  # How long the file itself is, to the second: "1:36:12". It always has the hours, so that
  # 29 minutes can't be taken for 29 hours.
  def video_runtime(video)
    minutes, seconds = video.duration.round.divmod(60)
    format("%d:%02d:%02d", *minutes.divmod(60), seconds)
  end

  # The line under a film's title. How long it is comes from the file, because cuts differ.
  def film_summary(video, movie)
    minutes = video.duration ? (video.duration / 60).round : movie.runtime
    [video.release_date&.year, video.edition, format_runtime(minutes), movie.certificate, movie.genres.first(3).join(", ").presence].compact.join(" · ")
  end

  # Why Canister wasn't sure which film a video is
  def match_problem(video)
    case video.movie_guesses&.dig("reason")
    when "no_year" then "There’s no year in the file’s name, so it could be another film with this title."
    when "title" then "The title isn’t quite the same."
    when "year" then "The title fits, but the year doesn’t."
    when "length" then "The title and year fit, but this file is a different length."
    when "several" then "More than one film fits."
    else "TMDB has nothing like it."
    end
  end

  # What TMDB says about a guess: "2005 · 1h 33m · Karyn Kusama"
  def guess_summary(guess)
    [guess["year"], format_runtime(guess["minutes"]), guess["directors"].presence].compact.join(" · ")
  end

  # The people here who are in the cast of a film or a show, by the name TMDB has for them.
  # Two people can share a name, and then it's only the one who's been added to its videos.
  def cast_people(cast, videos)
    names = cast.map { |actor| actor["name"].downcase }.uniq
    people = Person.left_joins(:aliases).where("LOWER(people.name) IN (:names) OR LOWER(person_aliases.name) IN (:names)", names: names)
      .includes(:aliases).distinct.to_a
    here = Contribution.where(video_id: videos.select(:id)).distinct.pluck(:person_id).to_set
    names.each_with_object({}) do |name, found|
      called = people.select { |person| [person.name, *person.aliases.map(&:name)].compact.any? { |known| known.downcase == name } }
      present = called.select { |person| here.include?(person.id) }
      found[name] = [present, called].find(&:one?)&.first
    end.compact
  end
end
