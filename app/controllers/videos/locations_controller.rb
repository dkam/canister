# Which library a video made from a marker is kept in
class Videos::LocationsController < ApplicationController
  # PATCH /videos/:video_id/location
  def update
    video = Video.find(params[:video_id])
    library = Library.visible.find(params[:library_id])
    ClipMover.new(video).move_to(library)
    redirect_to video, notice: "Moved to #{library.name}."
  rescue ClipMover::Error => error
    redirect_to video, alert: "#{error.message}."
  end
end
