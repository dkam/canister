# A TV show, a season at a time
class ShowsController < ApplicationController
  before_action :set_show

  # GET /shows/:id?season=2
  def show
    @seasons = @show.ordered_seasons
    @continue = ContinueWatching.new(Current.user).entry_for(@show)
    @season = @seasons.find { |season| season.param == params[:season] } || @continue&.video&.season || @seasons.first
    @episodes = @season ? @season.episode_versions : []
    @watches = Current.user.watches.where(video_id: @episodes.flatten.map(&:id)).includes(:video).index_by(&:video_id)
    @season_count, @episode_count = Show.counts([@show])[@show.id] || [0, 0]
  end

  # PATCH /shows/:id
  def update
    if @show.update(params.require(:show).permit(:title, :details, :rating, tag_ids: []))
      render json: {success: true, rating: @show.rating}
    else
      render json: {success: false, errors: @show.errors.full_messages}, status: :unprocessable_entity
    end
  end

  private

  def set_show
    @show = Show.find(params[:id])
  end
end
