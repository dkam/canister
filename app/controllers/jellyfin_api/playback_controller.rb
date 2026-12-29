# Apps play the original file. They handle more kinds of video than a browser, so
# nothing is converted for them.
class JellyfinApi::PlaybackController < JellyfinApi::BaseController
  include SendsVideoFiles

  before_action { @video = Video.find(record_id) }

  # POST /jellyfin/Items/:id/PlaybackInfo
  def info
    render json: {MediaSources: presenter.media_sources(@video), PlaySessionId: SecureRandom.hex(16)}
  end

  # GET /jellyfin/Videos/:id/stream
  # A player that asks for a range gets all of it. Unlike a browser, many take a
  # shorter answer for the end of the film.
  def stream
    @video = version_of(@video, query["mediasourceid"])
    if (url = @video.backend&.direct_url(@video.source_path))
      return redirect_to url, allow_other_host: true
    end

    type = Marcel::MimeType.for(name: @video.source_path)
    send_byte_range(size: @video.original_file_size, type: type) { |range| @video.each_original_chunk(range) }
  end
end
