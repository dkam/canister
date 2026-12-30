class TranscodeJob < ApplicationJob
  include WaitsForLibrary

  queue_as :long
  queue_with_priority(20)

  def perform(video_id)
    video = Video.find(video_id)
    TranscodeService.new(video: video).start
  end
end
