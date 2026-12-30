class GeneratePreviewJob < ApplicationJob
  include WaitsForLibrary

  queue_as :long
  queue_with_priority(10)

  def perform(video_id)
    video = Video.find(video_id)
    GeneratePreviewService.new(video: video).start
    video.broadcast_thumbnail_refresh if video.preview_clip.attached?
  end
end
