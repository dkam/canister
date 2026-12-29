# Every kind of media in one grid
class MediaController < ApplicationController
  include MediaSorting

  # GET /media
  def index
    items = MediaItem.filter(filter_params)
    items = items.full_search(params[:q]) if params[:q].present?
    @pagy, @items = pagy(apply_sort(items), limit: 48)
    preload_card_details(@items)

    # Only at the top of the page as it first opens, not among search results
    @continue = Current.user.watches.to_continue.includes(:video).limit(12) if request.query_parameters.empty?

    @filters_active = filter_params.any? || params[:q].present? || params[:sort].present?
    @libraries = Library.visible.order(:name)
    @studios = Studio.order(:name)
    @people = Person.where.not(name: [nil, ""]).order(:name)
    @tags = Tag.order(:name)
  end

  private

  # Only videos have people, so a plain includes would fail on the images
  def preload_card_details(items)
    ActiveRecord::Associations::Preloader.new(
      records: items.grep(Video), associations: [:studio, :people]
    ).call
  end

  def filter_params
    params.permit(:media_type, :untagged, :rating, :studio_id, :library_id, tags: [], filter_people: []).to_h.compact_blank
  end
end
