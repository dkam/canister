class Videos::StreamsController < ApplicationController
  include ActionController::Live

  before_action :set_video
  before_action :set_audio

  # Progressive MP4 streaming — FFmpeg pipe, fragmented MP4, smart codec selection
  def stream_mp4
    stream_config = @video.available_streams(audio: @audio).find { |s| s[:kind] == :progressive && s[:mime_type] == "video/mp4" }

    return head :not_found unless stream_config

    start_time = params[:start].to_f

    Rails.logger.info "Streaming video #{@video.id} as MP4 (video_copy: #{stream_config[:video_copy]}, audio_transcode: #{stream_config[:audio_transcode]}, start: #{start_time})"

    cmd = build_ffmpeg_command(stream_config, start_time)
    input = cmd[cmd.index("-i") + 1]

    Rails.logger.info "FFmpeg command: #{@video.redact_ffmpeg_input(cmd.join(" "), input: input)}"

    response.headers["Content-Type"] = "video/mp4"
    response.headers["Cache-Control"] = "no-store"

    # Chrome sends Range requests for video and requires 206 to start playing.
    # For a pipe we don't know the output size, so fake it with a large number.
    # The stream will end naturally via chunked encoding terminator.
    if request.headers["Range"]&.start_with?("bytes=0")
      response.status = 206
      response.headers["Content-Range"] = "bytes 0-999999999/1000000000"
    end

    transfer = start_transfer

    Open3.popen3(*cmd) do |stdin, stdout, stderr, wait_thr|
      bytes_written = 0

      # Consume stderr in background thread to prevent deadlock
      Thread.new do
        stderr_output = stderr.read
        Rails.logger.info "FFmpeg stderr: #{@video.redact_ffmpeg_input(stderr_output, input: input)}" if stderr_output.present?
      rescue IOError
      end

      # Stream to browser
      chunks = Enumerator.new { |out| out << stdout.readpartial(16_384) until stdout.eof? }
      chunks = Transfer::Meter.new(chunks, transfer) if transfer
      chunks.each do |chunk|
        bytes_written += chunk.length
        response.stream.write(chunk)
      end

      Rails.logger.info "Total bytes written: #{bytes_written}"
    end
  rescue ActionController::Live::ClientDisconnected, Errno::EPIPE
    Rails.logger.debug "Client disconnected during MP4 stream for video #{@video.id}"
  rescue => e
    Rails.logger.error "Error during MP4 stream for video #{@video.id}: #{e.class} - #{e.message}"
    raise e
  ensure
    response.stream.close
  end

  # HLS manifest — estimated uniform segments, process starts on first segment request
  def stream_hls
    stream_config = @video.available_streams(audio: @audio).find { |s| s[:kind] == :hls }
    return head :not_found unless stream_config

    manifest = Hls::ManifestBuilder.resolve(@video, stream_config) do |segment_idx|
      stream_hls_segment_video_url(@video, segment: segment_idx, audio: @audio&.fetch("index"))
    end

    render plain: manifest, content_type: "application/vnd.apple.mpegurl"
  end

  # HLS segment — delegates to StreamManager for FFmpeg lifecycle
  def stream_hls_segment
    segment = params[:segment].to_i
    config = @video.available_streams(audio: @audio).find { |s| s[:kind] == :hls }
    return head :not_found unless config

    result = Hls::StreamManager.instance.request_segment(@video, segment, config)
    case result
    when :ok
      file = Hls::StreamManager.instance.segment_path(@video, segment, config)
      start_transfer&.sent(file.size)
      send_file file,
        disposition: "inline", type: "video/MP2T"
    when Hls::StreamManager::TranscodeFailure
      Rails.logger.error "[HLS] video=#{@video.id} seg=#{segment} respond=502 #{result.message}"
      Rails.error.report(result, handled: true, severity: :error, context: {video_id: @video.id, segment: segment})
      render plain: "Transcode failed for video #{@video.id} (segment #{segment}):\n#{result.message}",
        status: :bad_gateway
    when :timeout
      Rails.logger.warn "[HLS] video=#{@video.id} seg=#{segment} respond=504 (waited #{Hls::StreamManager::SEGMENT_WAIT_TIMEOUT}s)"
      head :gateway_timeout
    else
      Rails.logger.warn "[HLS] video=#{@video.id} seg=#{segment} respond=404"
      head :not_found
    end
  end

  private

  def set_video
    @video = Video.find(params[:id])
  end

  # Which audio track to play, by its number in the file
  def set_audio
    return if params[:audio].blank?

    @audio = @video.audio_tracks.find { |track| track["index"].to_s == params[:audio] }
    head :not_found unless @audio
  end

  def start_transfer
    Transfer.start(video: @video, viewer: Transfer::Viewer.browser(Current.session, request), kind: :stream, via: :conversion)
  end

  def build_ffmpeg_command(config, start_time)
    input = @video.ffmpeg_input

    cmd = %w[ffmpeg -hide_banner -loglevel error]
    cmd += Hls::FfmpegCommand.input_opts(input)
    cmd += ["-ss", start_time.to_s] if start_time > 0
    cmd += ["-i", input]

    cmd += Hls::FfmpegCommand.audio_map(config[:audio_index])

    # Video codec — shared encoder selection (hardware-accelerated when available,
    # caps resolution, forces yuv420p). No forced keyframes: progressive MP4 isn't
    # segmented, so it doesn't need them.
    cmd += VideoEncoder.video_opts(copy: config[:video_copy])

    # Audio codec
    cmd += if config[:audio_transcode]
      %w[-c:a aac -ac 2]
    else
      # Copy audio (AAC or MP3)
      %w[-c:a copy]
    end

    # Output format
    cmd += %w[-movflags frag_keyframe+empty_moov -f mp4 pipe:1]

    cmd
  end
end
