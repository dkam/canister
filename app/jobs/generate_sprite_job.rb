class GenerateSpriteJob < ApplicationJob
  include WaitsForLibrary

  queue_as :long
  queue_with_priority(30)

  def perform(video_id)
    video = Video.find(video_id)
    begin
      GenerateSpriteService.new(video: video).start
    ensure
      video.finish_seek_previews
    end
  end
end
