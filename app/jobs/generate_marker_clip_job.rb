class GenerateMarkerClipJob < ApplicationJob
  queue_as :media

  def perform(marker_id)
    GenerateMarkerClipService.new(marker: VideoMarker.find(marker_id)).start
  end
end
