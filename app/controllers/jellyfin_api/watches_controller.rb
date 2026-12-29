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
    save_position(video)
    head :no_content
  end

  # POST /jellyfin/UserPlayedItems/:id
  def finish
    watch = user.watch_of(video)
    watch.mark_finished
    render json: presenter.user_data(video, watch)
  end

  # DELETE /jellyfin/UserPlayedItems/:id
  def destroy
    user.watches.where(video: video).delete_all
    render json: presenter.user_data(video, nil)
  end

  # POST /jellyfin/UserItems/:id/UserData
  # Out of 10 here, and 100 in Canister
  def user_data
    save_position(video, from: "playbackpositionticks")
    video.update!(rating: (body["rating"].to_f * 10).round.clamp(0, 100)) if body["rating"]
    render json: presenter.user_data(video, user.watches.find_by(video: video))
  end

  private

  def video = @video ||= Video.find(record_id)

  def save_position(video, from: "positionticks")
    ticks = Integer(body[from], exception: false)
    user.watch_of(video).reached(ticks / JellyfinApi::Presenter::TICKS.to_f) if ticks && !ticks.negative?
  end
end
