# Only videos are shared, so sharing a marker makes it into one first
class VideoMarkers::SharesController < ApplicationController
  before_action :set_marker

  # GET /videos/:video_id/video_markers/:video_marker_id/share
  # Waits for the video, and then leads to sharing it. The page refreshes when it's made.
  def show
    if @marker.promoted_video
      redirect_to video_shares_path(@marker.promoted_video)
    elsif @marker.promotion.nil?
      redirect_to marker_path(@marker)
    end
  end

  # POST /videos/:video_id/video_markers/:video_marker_id/share
  def create
    return head :unprocessable_entity unless @marker.end_seconds

    @marker.start_promotion
    redirect_to video_video_marker_share_path(@marker.video, @marker)
  end

  private

  def set_marker
    @marker = VideoMarker.find_by!(id: params[:video_marker_id], video_id: params[:video_id])
  end
end
