# Finds the faces in the frame a video is paused on, ready to be named
class Videos::FrameFacesController < ApplicationController
  MAX_FRAME_SIZE = 10.megabytes

  # POST /videos/:video_id/frame_faces
  # Takes the time in seconds, and the frame itself if the browser could read it
  def create
    video = Video.find(params[:video_id])
    at = params[:at].to_f.clamp(0, video.duration.to_f)
    frame = uploaded_frame
    found = frame ? Faces::FrameScan.faces_in(frame, at: at) : Faces::FrameScan.call(video, at: at)

    video.faces.leftover.destroy_all
    faces = found.map { |face| Face.create_from!(face, video: video) }
    return render plain: "No faces found in this frame.", status: :not_found if faces.empty?

    render partial: "videos/frame_faces/layer", formats: :html, locals: {faces: faces}
  rescue Faces::FrameScan::FrameUnavailable
    render plain: "Couldn’t read this frame. Is the video’s library online?", status: :service_unavailable
  end

  private

  def uploaded_frame
    return unless params[:frame].respond_to?(:read)

    jpeg = params[:frame].read(MAX_FRAME_SIZE)
    jpeg if jpeg&.start_with?("\xFF\xD8\xFF".b)
  end
end
