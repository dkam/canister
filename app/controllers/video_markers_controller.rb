class VideoMarkersController < ApplicationController
  before_action :set_video
  before_action :set_video_marker, except: :create

  # POST /videos/:video_id/video_markers
  # Takes the time in seconds. Opens the new marker for editing if asked to, or else
  # offers to tag it over the player.
  def create
    seconds = [params[:seconds].to_f, 0].max
    seconds = [seconds, @video.duration.to_f].min if @video.duration
    marker = @video.video_markers.create!(seconds: seconds.round(2))

    streams = [list_stream]
    streams << (params[:edit].present? ? editor_stream(marker) : quick_tags_stream(marker))
    render turbo_stream: streams, status: :created
  end

  # GET /videos/:video_id/video_markers/:id/edit
  def edit
    render partial: "video_markers/editor", locals: {marker: @video_marker}
  end

  # PATCH /videos/:video_id/video_markers/:id
  # The stars send JSON, and an open editor stays as it is
  def update
    return rate if request.format.json?

    unless @video_marker.update(video_marker_params)
      return render turbo_stream: editor_stream(@video_marker), status: :unprocessable_entity
    end

    streams = [list_stream, editor_stream(nil)]
    streams.concat(people_streams) if add_people_to_video
    render turbo_stream: streams
  end

  # DELETE /videos/:video_id/video_markers/:id
  def destroy
    @video_marker.destroy!
    render turbo_stream: [list_stream, editor_stream(nil)]
  end

  private

  def set_video
    @video = Video.find(params[:video_id])
  end

  def set_video_marker
    @video_marker = @video.video_markers.find(params[:id])
  end

  def rate
    saved = @video_marker.update(params.require(:video_marker).permit(:rating))
    render json: {success: saved, rating: @video_marker.rating}, status: saved ? :ok : :unprocessable_entity
  end

  def video_marker_params
    params.require(:video_marker).permit(:title, :start_time, :end_time, tag_ids: [], person_ids: [])
  end

  # Someone in a moment of the video is in the video. True if that added anyone.
  def add_people_to_video
    missing = @video_marker.people - @video.people
    @video.people << missing
    missing.any?
  end

  def list_stream
    turbo_stream.replace("marker-list", partial: "video_markers/list", locals: {video: @video.reload})
  end

  def editor_stream(marker)
    turbo_stream.replace("marker-editor", partial: "video_markers/editor", locals: {marker: marker})
  end

  def quick_tags_stream(marker)
    turbo_stream.update("quick-tags", partial: "video_markers/quick_tags", locals: {marker: marker})
  end

  def people_streams
    [
      turbo_stream.replace("people-picker", partial: "videos/people_picker", locals: {video: @video}),
      turbo_stream.replace("person-cards", partial: "videos/person_cards", locals: {video: @video})
    ]
  end
end
