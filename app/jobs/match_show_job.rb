# Asks TMDB which show this is, or for its new episodes
class MatchShowJob < ApplicationJob
  queue_as :default
  # Behind anything that somebody is waiting for
  queue_with_priority 10

  retry_on Tmdb::Busy, wait: 30.seconds, attempts: 10
  retry_on Tmdb::Error, wait: :polynomially_longer, attempts: 5
  # Every show would fail the same way, and the settings page says why
  discard_on Tmdb::Unauthorized

  # refresh: ask even if there's nothing new here
  def perform(show_id, refresh: false)
    client = Setting.current.tmdb or return
    # Somebody may have removed it, or two scans asked about it
    show = (refresh ? Show.where.not(tmdb_match: "removed") : Show.to_look_up).find_by(id: show_id) or return

    ShowMatcher.new(show, client).match
  end
end
