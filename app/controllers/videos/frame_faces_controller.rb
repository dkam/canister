# Finds the faces in the frame a video is paused on, ready to be named
class Videos::FrameFacesController < ApplicationController
  # POST /videos/:video_id/frame_faces
  def create
    video = Video.find(params[:video_id])
    at = params[:at].to_f.clamp(0, video.duration.to_f)
    found = Faces::FrameScan.call(video, at: at)

    video.faces.leftover.destroy_all
    faces = found.map { |face| Face.create_from!(face, video: video) }
    return render plain: "No faces found in this frame.", status: :not_found if faces.empty?

    render partial: "videos/frame_faces/layer", formats: :html, locals: {faces: faces}
  rescue Faces::FrameScan::FrameUnavailable
    render plain: "Couldn’t read this frame. Is the video’s library online?", status: :service_unavailable
  end
end
