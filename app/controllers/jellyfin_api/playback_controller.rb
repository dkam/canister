# Apps play the original file. They handle more kinds of video than a browser, so
# nothing is converted for them, except a download at a lower quality.
class JellyfinApi::PlaybackController < JellyfinApi::BaseController
  include SendsVideoFiles

  before_action { @video = Video.find(record_id) }

  # POST /jellyfin/Items/:id/PlaybackInfo
  # Some apps play the first, whichever they asked for
  def info
    @video = version_of(@video, body["mediasourceid"] || query["mediasourceid"])
    @video.learn_tracks
    sources = presenter.media_sources(@video)
    sources[0] = converted_source if sources.any? && converts?
    render json: {MediaSources: sources, PlaySessionId: SecureRandom.hex(16)}
  end

  # GET /jellyfin/Videos/:id/stream
  # A player that asks for a range gets all of it. Unlike a browser, many take a
  # shorter answer for the end of the film.
  def stream
    @video = version_of(@video, query["mediasourceid"])
    # A player takes its Authorization header along to the bucket, which refuses it
    if request.headers["Authorization"].blank? && (url = @video.backend&.direct_url(@video.source_path))
      Transfer.start(video: @video, viewer: viewer, kind: :stream, via: :bucket)
      return redirect_to url, allow_other_host: true
    end

    send_original :stream
  end

  # GET /jellyfin/Items/:id/Download
  # To keep on the device. A phone downloads in the background and may be cut off many
  # times, so it's always from here, where it can carry on however long it takes.
  def download
    return head :forbidden unless downloadable?

    send_original :download, version: @video.original_file_version
  end

  # GET /jellyfin/Videos/:id/converted.mp4
  # A download at a lower quality, sent while it's made. The size isn't known until it's
  # finished, and from then on it's a file like any other.
  def converted
    return head :forbidden unless downloadable?
    return head :service_unavailable unless @video.backend_available?

    conversion = DownloadConversion.new(@video, bitrate: query["bitrate"], audio: query["audio"].presence&.to_i)
    response.headers["Content-Type"] = "video/mp4"
    return head :ok if request.head?

    conversion.start
    if conversion.finished?
      transfer = {video: @video, viewer: viewer, kind: :download}
      return send_byte_range(size: conversion.path.size, type: "video/mp4", version: conversion.version, transfer: transfer) { |range|
        Library::LocalBackend.enum_for(:stream_file, conversion.path, range)
      }
    end

    # no-transform keeps Rack::Deflater from gzipping video
    response.headers["Cache-Control"] = "private, no-transform"
    transfer = Transfer.start(video: @video, viewer: viewer, kind: :download, from: 0, via: :conversion)
    self.response_body = transfer ? Transfer::Meter.new(converted_chunks(conversion, transfer), transfer, from: 0) : conversion.each_chunk
  rescue DownloadConversion::Error => e
    Rails.logger.warn "Video #{@video.id} wasn't converted for a download: #{e.message}"
    head :internal_server_error
  end

  private

  def downloadable? = @video.library.nil? || @video.backend.copyable?

  # An app asks for a download the way it asks to play, but it can take a converted file only
  # as an MP4. To play, it wants HLS, which isn't here yet, so it gets the original.
  def converts?
    downloadable? && takes_mp4? && DownloadConversion.needed?(@video, body["maxstreamingbitrate"])
  end

  def takes_mp4?
    profiles = request.request_parameters.dig("DeviceProfile", "TranscodingProfiles")
    Array(profiles).grep(Hash).any? do |profile|
      profile["Type"] == "Video" && profile["Protocol"] == "http" && profile["Container"].to_s.split(",").include?("mp4")
    end
  end

  # The phone downloads this address by itself, even after the app is closed, so the token
  # is in it
  def converted_source
    bitrate = body["maxstreamingbitrate"].to_i
    audio = DownloadConversion.audio(@video, body["audiostreamindex"]&.to_i)&.fetch("index")
    asked = {bitrate: bitrate, audio: audio, ApiKey: token, TranscodeReasons: "ContainerBitrateExceedsLimit"}.compact
    presenter.converted_source(@video, bitrate: bitrate, audio: audio,
      address: "/Videos/#{JellyfinApi::Guid.from_id(@video.id)}/converted.mp4?#{asked.to_query}")
  end

  # Nobody knows the size until the end, and a Transfer needs it to count as finished
  def converted_chunks(conversion, transfer)
    Enumerator.new do |out|
      conversion.each_chunk { |chunk| out << chunk }
      transfer.update!(size: conversion.path.size)
    end
  end

  def viewer = Transfer::Viewer.device(@device)

  def send_original(kind, **options)
    type = Marcel::MimeType.for(name: @video.source_path)
    transfer = {video: @video, viewer: viewer, kind: kind}
    send_byte_range(size: @video.original_file_size, type: type, transfer: transfer, **options) { |range| @video.each_original_chunk(range) }
  end
end
