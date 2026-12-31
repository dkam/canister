# What somebody with a shared link gets: a page with one video on it, and nothing else.
# It has no layout, scripts or addresses of the rest of Canister. Every action looks the
# link up again, so none of them outlives it.
class SharedVideosController < ApplicationController
  include SendsVideoFiles

  layout false

  allow_unauthenticated_access
  # The page has no session to keep a token in, and all this does is count
  skip_forgery_protection only: :play
  rate_limit to: 30, within: 1.minute, only: :play, with: -> { head :too_many_requests }

  before_action :keep_private
  before_action :set_share

  # GET /s/:token
  def show
    response.headers["Cache-Control"] = "no-store"
  end

  # GET /s/:token/video.mp4
  # Relayed even if the file is in a bucket, whose own address would outlive the link
  def video
    send_byte_range(size: @share.file_size, type: @share.file_type, max: Videos::DirectStreamsController::MAX_RANGE_BYTES, transfer: transfer(:stream)) do |range|
      @share.each_file_chunk(range)
    end
  end

  # GET /s/:token/download
  def download
    response.headers["Content-Disposition"] = ActionDispatch::Http::ContentDisposition.format(disposition: "attachment", filename: @share.file_name)
    send_byte_range(size: @share.file_size, type: @share.file_type, transfer: transfer(:download)) { |range| @share.each_file_chunk(range) }
  end

  # GET /s/:token/preview.mp4
  def preview = send_stored(@share.preview)

  # GET /s/:token/picture.jpg
  def picture = send_stored(@share.picture)

  # POST /s/:token/play
  # The page says when the video starts. Apps that fetch the page for a preview card don't
  # run its script, so they aren't counted.
  def play
    @share.played unless signed_in?
    head :no_content
  end

  private

  def set_share
    @share = Share.find_by_link(params[:token])
    return if @share
    return head :not_found unless action_name == "show"

    render :gone, status: :not_found
  end

  def transfer(kind) = {video: @share.video, viewer: Transfer::Viewer.visitor(@share, request), kind: kind}

  def keep_private
    response.headers["X-Robots-Tag"] = "noindex, nofollow"
    response.headers["Referrer-Policy"] = "no-referrer"
  end

  def send_stored(attachment)
    send_byte_range(size: attachment.byte_size, type: attachment.content_type) { |range| Share.each_blob_chunk(attachment, range) }
  end
end
