# Who is watching or downloading what at the moment, and the downloads of the last week.
class Activity
  # A player can have all of a video and send nothing more for the rest of it. It still says
  # where it is, so look back this far for what it's playing.
  LONGEST_VIEWING = 12.hours
  EARLIER = 20

  def current
    @current ||= begin
      transfers = Transfer.where(active_at: LONGEST_VIEWING.ago..).includes(:user, video: {season: :show}).order(active_at: :desc).to_a
      add_watches(transfers.select(&:stream?))
      transfers.select(&:current?).sort_by(&:created_at).reverse
    end
  end

  # Finished or cut off
  def earlier_downloads
    @earlier_downloads ||= Transfer.download.where.not(id: current.map(&:id)).includes(:user, video: {season: :show})
      .order(active_at: :desc).limit(EARLIER).to_a
  end

  private

  # A Watch says where a user is, but not on which device. That's taken to be the one that
  # was sent something last.
  def add_watches(streams)
    watches = Watch.where(last_watched_at: Transfer::QUIET_AFTER.ago.., video_id: streams.map(&:video_id).uniq)
      .includes(:video).index_by { |watch| [watch.user_id, watch.video_id] }
    streams.each { |stream| stream.watch = watches.delete([stream.user_id, stream.video_id]) }
  end
end
