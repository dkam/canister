# Builds one video's seek-bar previews, whatever its library is set to
class Videos::SeekPreviewsController < ApplicationController
  # POST /videos/:video_id/seek_previews
  def create
    video = Video.find(params[:video_id])
    video.build_seek_previews
    render turbo_stream: turbo_stream.replace("seek-previews", partial: "videos/seek_previews/panel", locals: {video: video})
  end
end
