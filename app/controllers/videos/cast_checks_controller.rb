# Looks through a video for people who haven't been named in it yet
class Videos::CastChecksController < ApplicationController
  # POST /videos/:video_id/cast_check
  def create
    video = Video.find(params[:video_id])
    video.start_cast_check
    render turbo_stream: turbo_stream.replace("cast-check", partial: "videos/cast_checks/panel", locals: {video: video})
  end
end
