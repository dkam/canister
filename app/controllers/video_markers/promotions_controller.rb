# Making a marker into a video of its own, and undoing that
class VideoMarkers::PromotionsController < ApplicationController
  before_action :set_marker

  # POST /videos/:video_id/video_markers/:video_marker_id/promotion
  def create
    return head :unprocessable_entity unless @marker.end_seconds

    @marker.start_promotion
    render_promotion
  end

  # DELETE /videos/:video_id/video_markers/:video_marker_id/promotion
  def destroy
    MarkerPromoter.new(@marker).demote
    render_promotion
  end

  private

  def set_marker
    @marker = VideoMarker.find_by!(id: params[:video_marker_id], video_id: params[:video_id])
  end

  def render_promotion
    render turbo_stream: turbo_stream.replace(helpers.dom_id(@marker, :promotion), partial: "video_markers/promotion", locals: {marker: @marker.reload})
  end
end
