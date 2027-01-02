# Every marker in the library, as playing clips, and each on a page of its own
class MarkersController < ApplicationController
  include Shuffling

  # GET /markers
  def index
    markers = VideoMarker.filter(filter_params)
    markers = markers.matching(params[:q]) if params[:q].present?
    markers = markers.includes(:tags, :people, :video).with_attached_clip
    @pagy, @markers = pagy(apply_sort(markers), limit: 24)

    @filters_active = filter_params.any? || params[:q].present? || params[:sort].present?
    @people = Person.where(id: VideoMarker.joins(:people).select("people.id")).order(:name)
    @tags = Tag.where(id: Tagging.where(taggable_type: "VideoMarker").select(:tag_id)).order(:name)
  end

  # GET /markers/:id
  def show
    @marker = VideoMarker.find(params[:id])
    @marker.video.learn_tracks if @marker.video.local?
  end

  private

  # The id breaks ties, so markers don't move between pages
  def apply_sort(markers)
    direction = params[:direction] == "asc" ? :asc : :desc

    case params[:sort]
    when "random" then shuffle(markers)
    when "title" then markers.reorder(Arel.sql("#{VideoMarker::LABEL_SQL} COLLATE NOCASE #{direction}, video_markers.id #{direction}"))
    when "rating" then markers.reorder(rating: direction, id: direction)
    else markers.reorder(created_at: direction, id: direction)
    end
  end

  def filter_params
    params.permit(:rating, tags: [], filter_people: []).to_h.compact_blank
  end
end
