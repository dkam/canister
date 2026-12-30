class GenerateScreenshotJob < ApplicationJob
  include WaitsForLibrary

  queue_as :media

  def perform(video_id, timecode = nil)
    video = Video.find(video_id)
    ScreenshotService.generate(video, seconds: timecode)
    video.broadcast_thumbnail_refresh if video.screenshots.exists?
  end
end
