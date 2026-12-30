class ImagesController < ApplicationController
  include MediaSorting

  before_action :set_image, except: :index

  # GET /images
  def index
    @images = Image.filter(filter_params)
    @images = @images.full_search(params[:q]) if params[:q].present?
    @pagy, @images = pagy(apply_sort(@images), limit: 48)

    @filters_active = filter_params.any? || params[:q].present? || params[:sort].present?
    @libraries = Library.visible.order(:name)
    @tags = Tag.order(:name)
  end

  # GET /images/:id
  def show
  end

  # PATCH /images/:id
  def update
    if @image.update(params.require(:image).permit(:title, :details, :date, :rating, tag_ids: []))
      render json: {
        success: true,
        title_display: @image.display_title,
        date_display: @image.date&.strftime("%b %-d, %Y"),
        rating: @image.rating
      }
    else
      render json: {success: false, errors: @image.errors.full_messages}, status: :unprocessable_entity
    end
  end

  # GET /images/:id/file
  # The original, untouched. GIFs animate by themselves this way.
  def file
    if (url = @image.direct_url)
      # Signed URLs differ each time. Reusing this redirect lets the browser
      # cache the picture behind it too.
      expires_in 1.hour
      return redirect_to url, allow_other_host: true
    end

    size = @image.file_size
    return head :not_found unless size&.positive?

    response.headers["Cache-Control"] = "private, max-age=3600, no-transform"
    response.headers["Content-Type"] = @image.content_type
    response.headers["Content-Length"] = size.to_s
    self.response_body = request.head? ? [] : @image.each_chunk(size)
  end

  # GET /images/:id/thumbnail
  def thumbnail
    unless @image.thumbnail.attached?
      # Not cached, so the real thumbnail shows up once it exists
      response.cache_control.replace(no_store: true)
      return send_file Rails.root.join("app/assets/images/no_thumbnail.svg"),
        disposition: "inline", type: "image/svg+xml"
    end

    expires_in 1.week
    send_data @image.thumbnail.download, disposition: "inline", type: "image/webp"
  end

  private

  def set_image
    @image = Image.find(params[:id])
  end

  def filter_params
    params.permit(:rating, :animated, :library_id, tags: []).to_h.compact_blank
  end
end
