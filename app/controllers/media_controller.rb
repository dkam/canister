# Every kind of media in one grid
class MediaController < ApplicationController
  include MediaSorting

  # GET /media
  def index
    @pagy, @cards = grid_page(MediaItem, filter_params, limit: 48)

    # Only at the top of the page as it first opens, not among search results
    @continue = ContinueWatching.new(Current.user).entries if request.query_parameters.empty?

    @filters_active = filter_params.any? || params[:q].present? || params[:sort].present?
    @libraries = Library.visible.order(:name)
    @studios = Studio.order(:name)
    @people = Person.where.not(name: [nil, ""]).order(:name)
    @tags = Tag.order(:name)
  end

  private

  def filter_params
    params.permit(:media_type, :untagged, :rating, :studio_id, :library_id, tags: [], filter_people: []).to_h.compact_blank
  end
end
