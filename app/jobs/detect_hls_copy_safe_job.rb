class DetectHlsCopySafeJob < ApplicationJob
  include WaitsForLibrary

  queue_as :media
  queue_with_priority(-5)

  def perform(video_id)
    Video.find(video_id).detect_hls_copy_safe!
  end
end
