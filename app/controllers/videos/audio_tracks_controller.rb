# The choice of audio for a video whose tracks aren't known yet. The player asks once it's
# open, because looking at a file on somebody's server could keep the page waiting.
class Videos::AudioTracksController < ApplicationController
  # GET /videos/:video_id/audio_tracks
  def show
    video = Video.find(params[:video_id])
    video.learn_tracks
    render json: helpers.audio_choices(video)
  end
end
