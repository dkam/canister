class GenerateMarkerClipJob < ApplicationJob
  include WaitsForLibrary

  queue_as :media

  def perform(marker_id)
    GenerateMarkerClipService.new(marker: VideoMarker.find(marker_id)).start
  end

  private

  def media_item = VideoMarker.find_by(id: arguments.first)&.video
end
