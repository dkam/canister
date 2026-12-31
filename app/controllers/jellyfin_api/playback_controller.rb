# Apps play the original file. They handle more kinds of video than a browser, so
# nothing is converted for them.
class JellyfinApi::PlaybackController < JellyfinApi::BaseController
  include SendsVideoFiles

  before_action { @video = Video.find(record_id) }

  # POST /jellyfin/Items/:id/PlaybackInfo
  # Some apps play the first, whichever they asked for
  def info
    @video = version_of(@video, body["mediasourceid"] || query["mediasourceid"])
    @video.learn_tracks
    render json: {MediaSources: presenter.media_sources(@video), PlaySessionId: SecureRandom.hex(16)}
  end

  # GET /jellyfin/Videos/:id/stream
  # A player that asks for a range gets all of it. Unlike a browser, many take a
  # shorter answer for the end of the film.
  def stream
    @video = version_of(@video, query["mediasourceid"])
    # A player takes its Authorization header along to the bucket, which refuses it
    if request.headers["Authorization"].blank? && (url = @video.backend&.direct_url(@video.source_path))
      return redirect_to url, allow_other_host: true
    end

    send_original
  end

  # GET /jellyfin/Items/:id/Download
  # To keep on the device. A phone downloads in the background and may be cut off many
  # times, so it's always from here, where it can carry on however long it takes.
  def download
    return head :forbidden unless @video.library.nil? || @video.backend.copyable?

    send_original version: @video.original_file_version
  end

  private

  def send_original(**options)
    type = Marcel::MimeType.for(name: @video.source_path)
    send_byte_range(size: @video.original_file_size, type: type, **options) { |range| @video.each_original_chunk(range) }
  end
end
