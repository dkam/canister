# Keeps what TMDB says about shows up to date. Runs every day (config/recurring.yml).
class RefreshShowsJob < ApplicationJob
  queue_as :default
  queue_with_priority 20

  # Shows a day. The rest are next.
  LIMIT = 100
  # TMDB often doesn't have a new episode's title and description when it comes out
  NEW_FOR = 14.days
  NEW_AFTER = 3.days

  def perform
    if Setting.current.tmdb
      due = Show.where("shows.tmdb_match != 'removed' AND shows.tmdb_looked_at < ?", Show::REFRESH_AFTER.ago)
      new = Show.where(tmdb_match: %w[found picked]).where("shows.tmdb_looked_at < ? AND #{Show::NEWEST_EPISODE_SQL} > ?", NEW_AFTER.ago, NEW_FOR.ago)
      due.or(new).order(:tmdb_looked_at).limit(LIMIT).ids.each { |id| MatchShowJob.perform_later(id, refresh: true) }
      Show.look_up
    end

    old = Show.where("shows.tmdb_looked_at < ?", Show::KEEP_FOR.ago)
    old.where.not(tmdb: nil).find_each(&:forget_tmdb)
    # The guesses are TMDB's too
    old.where.not(tmdb_guesses: nil).update_all(tmdb_guesses: nil, tmdb_match: nil)
  end
end
