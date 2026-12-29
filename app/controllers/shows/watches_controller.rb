# Whether the signed-in user has seen a season
class Shows::WatchesController < ApplicationController
  before_action :set_season

  # POST /shows/:show_id/seasons/:season_number/watch
  def create
    @season.mark_watched(Current.user)
    back
  end

  # DELETE /shows/:show_id/seasons/:season_number/watch
  def destroy
    @season.mark_unwatched(Current.user)
    back
  end

  private

  def set_season
    @show = Show.find(params[:show_id])
    @season = @show.seasons.find_by!(number: (params[:season_number] unless params[:season_number] == "other"))
  end

  def back
    redirect_to show_path(@show, season: @season.param), status: :see_other
  end
end
