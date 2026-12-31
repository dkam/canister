class VideosController < ApplicationController
  include MediaSorting

  before_action :set_video, only: [:show, :update, :screenshot, :preview, :webp, :vtt, :chapter_vtt, :sprite, :sprite_vtt]

  # GET /videos, /movies, /tv, /music-videos and /clips
  def index
    # The page of one kind, if this is one. Its routes say which.
    @kind = request.path_parameters[:video_kind]
    # Films are a wall of posters, once there are any
    @posters = @kind == "movie" && Movie.where.not(title: nil).exists?
    @pagy, @cards = grid_page(Video, grid_filters, **(@posters ? {limit: 48} : {}))

    @filters_active = video_filter_params.except(*("video_kind" if @kind)).any? || params[:q].present? || params[:sort].present?
    @libraries = Library.visible.order(:name)
    if @cards.empty?
      @no_clips = @kind == "clip" && Video.kind_clip.none?
      @clips_elsewhere = params[:library_id].present? && grid_filters.key?("without_clips") && Video.kind_clip.library_id(params[:library_id]).exists?
    end
    @studios = Studio.order(:name)
    @people = Person.where.not(name: [nil, ""]).order(:name)
    @tags = Tag.order(:name)
    prepare_posters if @posters
    @unmatched = Video.needing_a_pick.count if @kind == "movie" && Setting.current.tmdb
    render "videos/posters" if @posters
  end

  # GET /videos/:id
  def show
    JobQueue.hurry(@video)
    render :film if @video.known_movie
  end

  # PATCH /videos/:id
  def update
    person_ids = params[:video].delete(:person_ids) if params[:video]&.key?(:person_ids)
    tag_ids = params[:video].delete(:tag_ids) if params[:video]&.key?(:tag_ids)

    scalar_params = params[:video]&.keys&.intersect?(%w[title details date rating])
    updated = scalar_params ? @video.update(video_update_params) : true

    if updated
      @video.person_ids = person_ids.map(&:to_s) if person_ids
      @video.tag_ids = tag_ids.map(&:to_s) if tag_ids
      render json: {
        success: true,
        title_display: @video.film_title,
        date_display: @video.release_date&.strftime("%b %-d, %Y"),
        rating: @video.rating
      }
    else
      render json: { success: false, errors: @video.errors.full_messages }, status: :unprocessable_entity
    end
  end

  def screenshot
    if params[:seconds]
      expires_in 1.week
      data = @video.screenshot(seconds: params[:seconds], width: params[:width])
      send_data data, filename: "screenshot.jpg", disposition: "inline", type: "image/jpeg"
      return
    end

    screenshot = @video.screenshots.first
    unless screenshot&.image&.attached?
      # Don't cache the fallback — once the real screenshot is generated, the
      # browser should pick it up on the next request, not weeks later.
      response.cache_control.replace(no_store: true)
      return send_file Rails.root.join("app/assets/images/no_thumbnail.svg"),
        disposition: "inline", type: "image/svg+xml"
    end

    expires_in 1.week
    send_data screenshot.image.download, filename: "screenshot.jpg", disposition: "inline", type: "image/jpeg"
  end

  def preview
    return head :not_found unless @video.preview_clip.attached?

    send_data @video.preview_clip.download, disposition: "inline", type: "video/mp4"
  end

  def webp
    screenshot
  end

  def vtt
    head :not_found
  end

  def chapter_vtt
    send_data @video.chapter_vtt, disposition: "inline"
  end

  def sprite
    return head :not_found unless @video.sprite_image.attached?

    expires_in 1.week
    send_data @video.sprite_image.download, disposition: "inline", type: "image/jpeg"
  end

  def sprite_vtt
    return head :not_found unless @video.sprite_vtt.attached?

    expires_in 1.week
    send_data @video.sprite_vtt.download, disposition: "inline", type: "text/vtt"
  end

  private

  def prepare_posters
    ActiveRecord::Associations::Preloader.new(records: @cards, associations: {movie: {poster_attachment: :blob}}).call
    @watches = Current.user.watches.in_progress.where(video_id: @cards.map(&:id)).includes(:video).index_by(&:video_id)
  end

  def set_video
    # Try to find by UUID first
    @video = Video.find_by(id: params[:id])
    # If not found by UUID, try finding by any checksum
    @video ||= Checksum.find_by(hash_value: params[:id], hashable_type: Video.polymorphic_name)&.hashable

    raise ActiveRecord::RecordNotFound unless @video
  end

  def video_update_params
    params.require(:video).permit(:title, :details, :date, :rating)
  end

  # Videos leaves out clips, unless they're what was asked for
  def grid_filters
    video_filter_params.key?("video_kind") ? video_filter_params : video_filter_params.merge("without_clips" => true)
  end

  def video_filter_params
    params.permit(:video_kind, :rating, :resolution, :studio_id, :library_id, :has_markers, :q, :sort, :direction,
      tags: [], filter_people: [])
      .to_h
      .reject { |k, v| %w[q sort direction].include?(k) || v.blank? }
  end
end
