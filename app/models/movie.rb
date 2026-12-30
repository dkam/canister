# What TMDB says about a film. The videos of it each have their own title, rating, tags
# and markers, and whatever somebody typed there is shown instead of this.
#
# TMDB's terms are said to allow keeping its details for six months, so they're fetched
# again before that (RefreshMoviesJob), and forgotten if they can't be. The id stays, so
# a film that somebody picked is still known.
class Movie < ApplicationRecord
  REFRESH_AFTER = 5.months
  KEEP_FOR = 6.months
  # Enough for everyone who's credited in most films
  CAST = 40
  # Whose certificates to show
  COUNTRY = "US"

  has_one_attached :poster
  has_one_attached :backdrop
  has_many :videos, dependent: :nullify

  scope :due, -> { where("movies.fetched_at IS NULL OR movies.fetched_at < ?", REFRESH_AFTER.ago) }
  scope :too_old, -> { where("movies.fetched_at < ?", KEEP_FOR.ago) }

  # Made from what Tmdb::Client#movie answers
  def self.from_tmdb(answer)
    movie = create_or_find_by!(tmdb_id: answer.fetch("id").to_s)
    movie.update_from(answer)
    movie
  end

  def update_from(answer)
    crew = answer.dig("credits", "crew").to_a
    update!(
      title: answer["title"].presence,
      original_title: answer["original_title"].presence,
      imdb_id: answer["imdb_id"].presence,
      date: self.class.date_in(answer),
      runtime: answer["runtime"].to_i.nonzero?,
      details: answer["overview"].presence,
      certificate: certificate_in(answer),
      genres: answer["genres"].to_a.filter_map { |genre| genre["name"].presence },
      directors: crew.select { |person| person["job"] == "Director" }.filter_map { |person| person["name"].presence }.uniq,
      cast: answer.dig("credits", "cast").to_a.sort_by { |person| person["order"].to_i }.first(CAST)
        .map { |person| {"name" => person["name"].to_s, "role" => person["character"].to_s, "picture" => person["profile_path"]} },
      poster_path: answer["poster_path"].presence,
      backdrop_path: answer["backdrop_path"].presence,
      fetched_at: Time.current
    )
    # A new title is what its videos are called
    Video.parse_titles(videos.ids) if saved_change_to_title? || saved_change_to_date?
    FetchMoviePicturesJob.perform_later(id)
  end

  def self.date_in(answer)
    Date.iso8601(answer["release_date"].to_s)
  rescue Date::Error
    nil
  end

  # Whether there's anything to show
  def known? = title.present?

  def year = date&.year

  # Drops everything of TMDB's but the id
  def forget
    poster.purge_later
    backdrop.purge_later
    update!(title: nil, original_title: nil, imdb_id: nil, date: nil, runtime: nil, details: nil, certificate: nil,
      genres: [], directors: [], cast: [], poster_path: nil, backdrop_path: nil, fetched_at: nil)
    Video.parse_titles(videos.ids)
  end

  private

  def certificate_in(answer)
    country = answer.dig("release_dates", "results").to_a.find { |result| result["iso_3166_1"] == COUNTRY }
    country&.dig("release_dates").to_a.filter_map { |release| release["certification"].presence }.first
  end
end
