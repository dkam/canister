# Fetches TMDB's details again before they're too old to keep, and forgets any that are.
# Runs every day (config/recurring.yml).
class RefreshMoviesJob < ApplicationJob
  queue_as :default
  queue_with_priority 20

  retry_on Tmdb::Busy, wait: 1.minute, attempts: 10

  # Films a day. The rest are next.
  LIMIT = 200

  def perform
    refresh if Setting.current.tmdb
    Movie.too_old.find_each(&:forget)

    # The guesses are TMDB's too
    old = Video.where.not(movie_guesses: nil).where("media_items.movie_looked_at < ?", Movie::REFRESH_AFTER.ago)
    old.update_all(movie_guesses: nil, movie_match: nil)
    Video.look_for_movies
  end

  private

  def refresh
    client = Setting.current.tmdb
    Movie.due.order(:fetched_at).limit(LIMIT).each do |movie|
      movie.update_from(client.movie(movie.tmdb_id))
    rescue Tmdb::NotFound
      # TMDB removes duplicates. Its videos are looked for again.
      movie.videos.update_all(movie_match: nil)
      ids = movie.videos.ids
      movie.destroy!
      Video.parse_titles(ids)
    end
  rescue Tmdb::Busy
    raise
  rescue Tmdb::Error => e
    # They last another month, so tomorrow will do
    Rails.logger.warn("Couldn't refresh films from TMDB: #{e.message}")
  end
end
