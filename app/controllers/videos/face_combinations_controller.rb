# Combines unnamed people in a video who turn out to be the same person
class Videos::FaceCombinationsController < ApplicationController
  # POST /videos/:video_id/face_combination
  def create
    video = Video.find(params[:video_id])
    # One may have been answered on another page
    Stranger.combine(Stranger.where(id: video.face_groups.where(id: params[:face_group_ids]).select(:stranger_id)).to_a)
    render turbo_stream: turbo_stream.replace("cast-check", partial: "videos/cast_checks/panel", locals: {video: video})
  end
end
