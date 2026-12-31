# Asks TMDB which film a video is
class MatchMovieJob < ApplicationJob
  queue_as :default
  # Behind anything that somebody is waiting for
  queue_with_priority 10

  retry_on Tmdb::Busy, wait: 30.seconds, attempts: 10
  retry_on Tmdb::Error, wait: :polynomially_longer, attempts: 5
  # Every film would fail the same way, and the settings page says why
  discard_on Tmdb::Unauthorized

  def perform(video_id)
    client = Setting.current.tmdb or return
    video = Video.find(video_id)
    # Somebody may have picked one since. The running time isn't known until it's been
    # probed, which asks again.
    return unless video.needs_movie? && video.probed?

    MovieMatcher.new(video, client).match
  end
end
