class CastCheckJob < ApplicationJob
  include WaitsForLibrary

  queue_as :long

  def perform(video_id)
    video = Video.find(video_id)
    begin
      video.cast_check_reached(0)
      Faces::CastCheck.new(video).call
      video.finish_cast_check("done")
    rescue Faces::FrameScan::FrameUnavailable => e
      Rails.logger.warn("Cast check of video #{video.id} stopped: #{e.message}")
      video.finish_cast_check("failed")
    rescue
      video.finish_cast_check("failed")
      raise
    end
  end
end
