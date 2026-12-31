# Which film a video is, according to TMDB
class Videos::MoviesController < ApplicationController
  before_action :set_video
  before_action :set_client, only: [:show, :update]
  rescue_from Tmdb::Error do |error|
    redirect_back fallback_location: @video, alert: error.message, status: :see_other
  end

  # GET /videos/:video_id/movie?q=
  # Searches TMDB, for when none of the guesses is right
  def show
    clues = MovieMatcher.clues(@video)
    @query = params[:q].presence
    @films = search(@query) if @query
    @query ||= [clues.title, clues.year].compact.join(" ")
  end

  # PATCH /videos/:video_id/movie
  def update
    @video.match_movie(Movie.from_tmdb(@client.movie(params[:tmdb_id])), match: "picked")
    # From the list, there's another to do
    redirect_to params[:from] == "matching" ? movies_matching_path : @video, status: :see_other
  end

  # DELETE /videos/:video_id/movie
  def destroy
    @video.remove_movie
    redirect_to @video, status: :see_other
  end

  private

  def set_video
    @video = Video.find(params[:video_id])
  end

  def set_client
    @client = Setting.current.tmdb
    redirect_to settings_path, alert: "Add a TMDB key first." unless @client
  end

  # "Heat 1995" looks in that year, unless there's nothing: it could be "Blade Runner 2049"
  def search(query)
    title, year = query.match(/\A(.+?)\s*\(?((?:18|19|20)\d{2})\)?\s*\z/)&.captures
    found = @client.search(title, year: year) if year
    found = @client.search(query) if found.blank?
    found.first(10).map { |film| MovieMatcher.guess(film) }
  end
end
