# Takes the picture that somebody picked for a marker. Without one, its page shows the
# start of its clip.
class GenerateMarkerPictureJob < ApplicationJob
  include WaitsForLibrary

  queue_as :media

  def perform(marker_id)
    marker = VideoMarker.find(marker_id)
    seconds = marker.picture_seconds
    return unless seconds

    Tempfile.create(["marker", ".jpg"]) do |file|
      ScreenshotService.grab(marker.video, seconds, file.path)
      # Another frame was picked meanwhile, so another job is on its way with it
      return unless marker.reload.picture_seconds == seconds

      File.open(file.path) { |picture| marker.picture.attach(io: picture, filename: "marker_#{marker.id}.jpg", content_type: "image/jpeg") }
    end
    marker.video.broadcast_refresh_to marker.video
  end

  private

  def media_item = VideoMarker.find_by(id: arguments.first)&.video
end
