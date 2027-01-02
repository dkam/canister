module Streamable
  extend ActiveSupport::Concern

  # RFC 6381 codec strings, keyed by ffprobe codec name. These are what the
  # browser's canPlayType() understands. Profile and level aren't stored, so they
  # are typical values: enough to learn whether a decoder exists. A file outside
  # what that decoder handles fails to load, and the player moves on to HLS.
  VIDEO_CODEC_STRINGS = {
    "h264" => "avc1.640028",
    "h265" => "hvc1.1.6.L120.B0",
    "hevc" => "hvc1.1.6.L120.B0",
    "vp8" => "vp8",
    "vp9" => "vp09.00.40.08",
    "av1" => "av01.0.08M.08"
  }.freeze

  AUDIO_CODEC_STRINGS = {
    "aac" => "mp4a.40.2",
    "mp3" => "mp4a.6B",
    "opus" => "opus",
    "vorbis" => "vorbis",
    "flac" => "flac",
    "ac3" => "ac-3",
    "eac3" => "ec-3"
  }.freeze

  # What each container may hold and still be worth offering for direct playback.
  # Deliberately wider than any one browser supports: the browser has the last word.
  MP4_CONTAINER = {
    mime_type: "video/mp4",
    video: %w[h264 h265 hevc vp9 av1],
    audio: %w[aac mp3 opus flac ac3 eac3]
  }.freeze
  WEBM_CONTAINER = {
    mime_type: "video/webm",
    video: %w[vp8 vp9 av1],
    audio: %w[opus vorbis]
  }.freeze
  MKV_CONTAINER = {
    mime_type: "video/x-matroska",
    video: %w[h264 h265 hevc vp8 vp9 av1],
    audio: %w[aac mp3 opus vorbis flac ac3 eac3]
  }.freeze

  DIRECT_CONTAINERS = {
    ".mp4" => MP4_CONTAINER,
    ".m4v" => MP4_CONTAINER,
    ".mov" => MP4_CONTAINER,
    ".webm" => WEBM_CONTAINER,
    ".mkv" => MKV_CONTAINER
  }.freeze

  # Returns an ordered list of available stream descriptors.
  # URLs are intentionally omitted — the caller (controller/view) resolves those.
  #
  # Each entry: { kind:, mime_type:, label:, seek_mode:, video_copy:, audio_transcode: }
  #   kind:      :direct — byte-range serve of source/transcode file
  #              :hls — FFmpeg segments
  #              :progressive — FFmpeg pipe (fragmented MP4/WebM, seeks via ?start=)
  #   play_type: only on :direct — MIME type with codecs. The player skips the
  #              stream unless the browser says it can play this.
  #
  # audio is one of audio_tracks, to hear that one. Without it, FFmpeg or the browser
  # picks. Browsers can't be told which to play from the original file.
  def available_streams(audio: nil)
    # A remote backend that's down can serve nothing — don't offer streams
    # the player would only fail to load.
    return [] unless backend_available?

    streams = []

    if direct_streamable? && (audio.nil? || audio == direct_audio_track)
      streams << {kind: :direct, mime_type: direct_mime_type, play_type: direct_play_type, label: "Direct stream", seek_mode: :byte_range, video_copy: true, audio_transcode: false}
    end

    hls_stream = build_hls_stream(audio)
    streams << hls_stream if hls_stream

    mp4_stream = build_mp4_stream(audio)
    streams << mp4_stream if mp4_stream

    streams
  end

  def direct_mime_type
    direct_container&.fetch(:mime_type) || "application/octet-stream"
  end

  private

  def direct_streamable?
    return false unless direct_container && stream_file_exists?

    video, audio = direct_codecs
    video.in?(direct_container[:video]) &&
      (audio.blank? || audio.in?(direct_container[:audio]))
  end

  def direct_play_type
    video, audio = direct_codecs
    codecs = [VIDEO_CODEC_STRINGS.fetch(video), AUDIO_CODEC_STRINGS[audio]].compact
    %(#{direct_mime_type}; codecs="#{codecs.join(", ")}")
  end

  def direct_container
    DIRECT_CONTAINERS[File.extname(transcoded? ? transcode_path : source_path).downcase]
  end

  # The stored codecs describe the source. TranscodeService always writes H.264/AAC.
  def direct_codecs
    transcoded? ? ["h264", audio_codec.presence && "aac"] : [video_codec, audio_codec]
  end

  # Not checked for remote libraries: it would cost a request per page view and
  # per HLS segment. If the file is gone, the stream itself answers 404.
  def stream_file_exists?
    return true if transcoded? || remote?

    media_exists?
  end

  # FFmpeg converts these two, so they do for any codec, such as the MPEG-4 of an old
  # AVI. A blank one hasn't been probed yet.
  def build_hls_stream(audio = nil)
    return nil if video_codec.blank?

    video_copy = video_codec == "h264" && hls_copy_safe == true

    {
      kind: :hls,
      mime_type: "application/vnd.apple.mpegurl",
      label: "HLS",
      seek_mode: :hls,
      # Stream-copy only when the source's keyframes already sit on the segment
      # grid. Otherwise copied segments drift from the uniform manifest and seek
      # restarts land on different keyframes, causing periodic forward jumps.
      # Re-encoding with forced keyframes (the non-copy path) avoids this.
      video_copy: video_copy,
      # Copied audio starts at the keyframe before the place that was asked for, but
      # converted video starts exactly there. Together they'd put the segments after a
      # seek out of step, so the audio is only copied along with the video.
      audio_transcode: !video_copy || !copyable_audio?(audio),
      audio_index: audio&.fetch("index")
    }
  end

  def build_mp4_stream(audio = nil)
    return nil if video_codec.blank?

    video_copy = video_codec == "h264"
    audio_copy = copyable_audio?(audio)

    label_parts = []
    label_parts << "MP4"
    label_parts << "(H.264 copy)" if video_copy
    label_parts << "AAC transcode" if !audio_copy && audio_codec.present?

    {
      kind: :progressive,
      mime_type: "video/mp4",
      label: label_parts.join(" "),
      seek_mode: :timestamp,
      video_copy: video_copy,
      audio_transcode: !audio_copy,
      audio_index: audio&.fetch("index")
    }
  end

  # The stored codec is that of the first track
  def copyable_audio?(audio) = (audio ? audio["codec"] : audio_codec).in?(%w[aac mp3])

  # What a browser plays from the file: the first track, whichever is marked as the
  # default. A transcode has only the one that FFmpeg picked.
  def direct_audio_track = transcoded? ? default_audio_track : audio_tracks.first
end
