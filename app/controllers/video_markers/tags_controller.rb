# Tagging a marker from the box that B puts over the player
class VideoMarkers::TagsController < ApplicationController
  # PATCH /videos/:video_id/video_markers/:video_marker_id/tags
  # Leaves the editor alone, because another marker may be open in it
  def update
    marker = VideoMarker.find_by!(id: params[:video_marker_id], video_id: params[:video_id])
    marker.update!(params.require(:video_marker).permit(tag_ids: []))
    render turbo_stream: turbo_stream.replace("marker-list", partial: "video_markers/list", locals: {video: marker.video})
  end
end
