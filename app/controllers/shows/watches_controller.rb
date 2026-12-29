# Whether the signed-in user has seen a season
class Shows::WatchesController < ApplicationController
  before_action :set_season

  # POST /shows/:show_id/seasons/:season_number/watch
  def create
    # In order, so that Continue watching goes on from the last of them
    @season.episode_versions.each { |(video, *)| Current.user.watch_of(video).mark_finished unless seen?(video) }
    back
  end

  # DELETE /shows/:show_id/seasons/:season_number/watch
  def destroy
    Current.user.watches.where(video_id: @season.episodes.select(:id)).delete_all
    back
  end

  private

  def set_season
    @show = Show.find(params[:show_id])
    @season = @show.seasons.find_by!(number: (params[:season_number] unless params[:season_number] == "other"))
  end

  def seen?(video) = Current.user.watches.finished.exists?(video: video)

  def back
    redirect_to show_path(@show, season: @season.param), status: :see_other
  end
end
