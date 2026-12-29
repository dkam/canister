class GenerateSpriteJob < ApplicationJob
  queue_as :media

  def perform(video_id)
    video = Video.find(video_id)
    begin
      GenerateSpriteService.new(video: video).start
    ensure
      video.finish_seek_previews
    end
  end
end
