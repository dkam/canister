# Where someone has got to, as an app reports it. It's the same record the website
# uses, so a film started on one carries on in the other.
class JellyfinApi::WatchesController < JellyfinApi::BaseController
  # POST /jellyfin/Sessions/Playing
  # Nothing has been watched yet, and it may not say where it's starting from
  def started
    head :no_content
  end

  # POST /jellyfin/Sessions/Playing/Progress, and .../Stopped at the end
  def update
    video = Video.find(JellyfinApi::Guid.to_id(body["itemid"]) || raise(ActiveRecord::RecordNotFound))
    save_position(version_of(video, body["mediasourceid"]))
    head :no_content
  end

  # POST /jellyfin/UserPlayedItems/:id
  # A show or a season is all of its episodes
  def finish
    folder? ? item.mark_watched(user) : user.watch_of(item).mark_finished
    render json: presenter.user_data(item)
  end

  # DELETE /jellyfin/UserPlayedItems/:id
  def destroy
    folder? ? item.mark_unwatched(user) : user.watches.where(video: item.versions).delete_all
    render json: presenter.user_data(item)
  end

  # POST /jellyfin/UserItems/:id/UserData
  # Out of 10 here, and 100 in Canister
  def user_data
    save_watched unless folder?
    item.update!(rating: (body["rating"].to_f * 10).round.clamp(0, 100)) if body["rating"] && !item.is_a?(Season)
    render json: presenter.user_data(item)
  end

  private

  def item
    @item ||= Video.find_by(id: record_id) || Show.find_by(id: record_id) || Season.find(record_id)
  end

  def folder? = !item.is_a?(Video)

  # An app that was offline sends what was watched when it's back, with when that was
  def save_watched
    if body["played"] == true
      user.watch_of(item).mark_finished
    elsif body["played"] == false && body["playbackpositionticks"].to_i.zero?
      return user.watches.where(video: item.versions).delete_all
    else
      save_position(item, from: "playbackpositionticks")
    end
    user.watches.where(video: item).update_all(last_watched_at: [played_at, Time.current].min) if played_at
  end

  def played_at
    Time.zone.parse(body["lastplayeddate"].to_s)
  rescue ArgumentError
    nil
  end

  def save_position(video, from: "positionticks")
    ticks = Integer(body[from], exception: false)
    user.watch_of(video).reached(ticks / JellyfinApi::Presenter::TICKS.to_f) if ticks && !ticks.negative?
  end
end
