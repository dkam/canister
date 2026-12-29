# What a show holds. Episodes and seasons can also be found through /Items.
class JellyfinApi::ShowsController < JellyfinApi::BaseController
  # GET /jellyfin/Shows/:id/Seasons
  def seasons
    list presenter.items(visible_seasons(show))
  end

  # GET /jellyfin/Shows/:id/Episodes?seasonId=
  # One for each episode, however many versions there are
  def episodes
    seasons = visible_seasons(show)
    seasons = seasons.select { |season| season.id == JellyfinApi::Guid.to_id(query["seasonid"]) } if query["seasonid"].present?
    seasons = seasons.select { |season| season.number.to_s == query["season"].to_s } if query["season"].present?
    versions = seasons.flat_map { |season| season.episode_versions(JellyfinApi::ItemQuery.visible_videos) }
    started = user.watches.in_progress.where(video_id: versions.flatten.map(&:id)).pluck(:video_id, :last_watched_at).to_h
    episodes = versions.map { |videos| videos.select { |video| started[video.id] }.max_by { |video| started[video.id] } || videos.first }

    start = query["startindex"].to_i.clamp(0..)
    page = episodes.drop(start)
    page = page.first(query["limit"].to_i.clamp(0..)) if query["limit"].present?
    list presenter.items(page), total: episodes.size, start: start
  end

  # GET /jellyfin/Shows/NextUp
  # The episode after the last that was finished, for each show. One that's part-way
  # through is in UserItems/Resume, and here as well unless the app says not to.
  def next_up
    entries = query["seriesid"].present? ? [next_in_show].compact : continue_watching.shows
    entries = entries.reject(&:started?) if query["enableresumable"] == "false"
    list presenter.items(entries.map { |entry| entry.started? ? entry.video : entry.video.versions.first })
  end

  private

  def show = @show ||= Show.find(record_id)

  def visible_seasons(show)
    held = JellyfinApi::ItemQuery.visible_videos.where(season_id: show.seasons.map(&:id)).distinct.pluck(:season_id)
    show.ordered_seasons.select { |season| held.include?(season.id) }
  end

  # A show that hasn't been started begins with its first episode
  def next_in_show
    show = Show.find_by(id: JellyfinApi::Guid.to_id(query["seriesid"])) or return
    return continue_watching.entry_for(show) if user.watches.where(video_id: show.episodes.select(:id)).exists?

    first = visible_seasons(show).first&.episode_versions(JellyfinApi::ItemQuery.visible_videos)&.first&.first
    ContinueWatching::Entry.new(first) if first
  end
end
