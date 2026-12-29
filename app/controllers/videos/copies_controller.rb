# Copies of a video's file being made in other libraries. See FileCopy.
class Videos::CopiesController < ApplicationController
  before_action :set_video

  # POST /videos/:video_id/copies
  def create
    copy = FileCopy.start(@video, Library.takes_copies.find(params[:library_id]))
    render_panel(problem: ("#{copy.errors.full_messages.first}." unless copy.persisted?))
  end

  # PATCH /videos/:video_id/copies/:id
  # Resumes it
  def update
    copy = @video.file_copies.find_by(id: params[:id])
    return render_panel unless copy

    copy.resume
    render turbo_stream: turbo_stream.replace(copy, partial: "file_copies/copy", locals: {copy: copy})
  end

  # DELETE /videos/:video_id/copies/:id
  def destroy
    copy = @video.file_copies.find_by(id: params[:id])
    copy&.destroy!
    render_panel(streams: copy ? [turbo_stream.remove("#{helpers.dom_id(copy)}_row")] : [])
  end

  private

  def set_video
    @video = Video.find(params[:video_id])
  end

  def render_panel(problem: nil, streams: [])
    render turbo_stream: [turbo_stream.replace("copies", partial: "videos/copies/panel", locals: {video: @video, problem: problem}), *streams]
  end
end
