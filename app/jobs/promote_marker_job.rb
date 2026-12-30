class PromoteMarkerJob < ApplicationJob
  include WaitsForLibrary

  queue_as :long

  def perform(marker_id)
    marker = VideoMarker.find(marker_id)
    begin
      MarkerPromoter.new(marker).promote
    rescue
      marker.update_columns(promotion: "failed")
      raise
    ensure
      marker.broadcast_promotion
    end
  end

  private

  def media_item = VideoMarker.find_by(id: arguments.first)&.video
end
