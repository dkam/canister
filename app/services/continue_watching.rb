# What someone could carry on with, the latest first. A film appears while it's
# part-way through. A show has one entry, for the episode they're in the middle of or
# the one after the last they finished.
class ContinueWatching
  LIMIT = 12

  # watch is nil for an episode that hasn't been started
  Entry = Struct.new(:video, :watch, :at) do
    def show = video.show
  end

  def initialize(user)
    @user = user
  end

  def entries
    (films + shows).sort_by(&:at).reverse.first(LIMIT)
  end

  # The one for a show, nil if there's nothing to carry on with
  def entry_for(show)
    watch = latest_watches.where(seasons: {show_id: show.id}).first
    entry(watch) if watch
  end

  private

  def films
    @user.watches.to_continue.merge(Video.where(season_id: nil)).includes(:video).limit(LIMIT)
      .map { |watch| Entry.new(watch.video, watch, watch.last_watched_at) }
  end

  # Finishing a show leaves nothing to show for it, so look past the first few
  def shows
    latest_watches.limit(LIMIT * 4).lazy.filter_map { |watch| entry(watch) }.first(LIMIT)
  end

  # The last thing they watched of each show. SQLite takes the rest of the row from the
  # one that has the MAX.
  def latest_watches
    ids = @user.watches.joins(video: :season).where(continuing: true)
      .where("watches.position >= ? OR watches.play_count > 0", Watch::STARTED_AFTER)
      .group("seasons.show_id").select("watches.id, MAX(watches.last_watched_at)")
    @user.watches.where("watches.id IN (SELECT id FROM (#{ids.to_sql}))").joins(video: :season)
      .includes(video: {season: :show}).order(last_watched_at: :desc, id: :desc)
  end

  def entry(watch)
    return Entry.new(watch.video, watch, watch.last_watched_at) if watch.resume_at

    video = next_unseen(watch.video)
    Entry.new(video, @user.watches.find_by(video: video), watch.last_watched_at) if video
  end

  # An episode counts as seen if any version of it has been
  def next_unseen(video)
    seen = Video.where(id: @user.watches.finished.select(:video_id), season_id: video.show.seasons.select(:id))
      .pluck(:season_id, :episode_number).to_set
    id, = video.later_episodes.pluck(:id, :season_id, :episode_number).find { |_, *episode| seen.exclude?(episode) }
    Video.includes(season: :show).find(id) if id
  end
end
