class PromoteMarkerJob < ApplicationJob
  queue_as :media

  def perform(marker_id)
    marker = VideoMarker.find(marker_id)
    begin
      MarkerPromoter.new(marker).promote
    rescue
      marker.update_columns(promotion: "failed")
      raise
    ensure
      marker.broadcast_list
    end
  end
end
