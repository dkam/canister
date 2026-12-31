require "open3"

class ProbeVideoJob < ApplicationJob
  include WaitsForLibrary

  queue_as :media
  # Lower number = higher priority. Probe runs ahead of preview/sprite/screenshot
  # generators so duration/codec are known fast and videos become playable sooner.
  queue_with_priority(-10)

  def perform(video_id)
    Video.find(video_id).probe!
  end

  # timeout: how many seconds it may take, for when somebody is waiting
  def self.ffprobe(path, timeout: nil)
    command = [
      *(["timeout", "-s", "KILL", timeout.to_s] if timeout),
      FFMPEG.ffprobe_binary,
      "-probesize", "1M",
      "-analyzeduration", "1M",
      "-i", path,
      "-print_format", "json",
      "-show_format", "-show_streams", "-show_error"
    ]

    stdout, _stderr, _status = Open3.capture3(*command)
    data = JSON.parse(stdout, symbolize_names: true)

    video_stream = data[:streams]&.find { |s| s[:codec_type] == "video" }
    audio_stream = data[:streams]&.find { |s| s[:codec_type] == "audio" }
    format = data[:format] || {}

    framerate = if video_stream && video_stream[:avg_frame_rate] != "0/0"
                  Rational(video_stream[:avg_frame_rate]).to_f
                end

    {
      duration: format[:duration]&.to_f,
      bitrate: format[:bit_rate]&.to_i,
      video_codec: video_stream&.dig(:codec_name),
      audio_codec: audio_stream&.dig(:codec_name),
      width: video_stream&.dig(:width),
      height: video_stream&.dig(:height),
      framerate: framerate,
      tracks: tracks(data[:streams])
    }
  end

  # The picture, sound and subtitles, for players that offer a choice. Nil if it couldn't
  # look. Cover art is a picture too, but it isn't the video.
  def self.tracks(streams)
    streams&.filter_map do |stream|
      next unless %w[video audio subtitle].include?(stream[:codec_type])

      tags = stream.fetch(:tags, {}).transform_keys(&:downcase)
      flags = stream.fetch(:disposition, {})
      next if flags[:attached_pic] == 1

      {
        index: stream[:index],
        type: stream[:codec_type],
        codec: stream[:codec_name],
        language: (tags[:language] unless tags[:language] == "und"),
        title: tags[:title],
        channels: stream[:channels],
        layout: stream[:channel_layout],
        default: flags[:default] == 1,
        forced: flags[:forced] == 1
      }.compact.stringify_keys
    end
  end

  # Seconds of leeway when matching a keyframe to a segment-grid boundary.
  KEYFRAME_EPSILON = 0.1
  # How far into the file to sample keyframes. GOP structure is consistent from
  # the start, so an opening window is a reliable proxy without reading remote
  # files in full.
  KEYFRAME_SAMPLE_WINDOW = 20.0

  # True when the source already carries a keyframe on every HLS segment
  # boundary (0s, 2s, 4s, ...). Only then can HLS stream-copy produce segments
  # that match the uniform manifest and reproduce across seek-restarts; otherwise
  # the video must be re-encoded with forced keyframes. See Streamable.
  def self.keyframes_grid_aligned?(path)
    grid = Hls::StreamManager::SEGMENT_DURATION
    times = keyframe_times(path, KEYFRAME_SAMPLE_WINDOW)
    return false if times.empty?
    # A non-zero first keyframe means no clean cut at segment 0.
    return false if times.first > KEYFRAME_EPSILON

    boundary = 0.0
    last = times.last
    while boundary <= last + KEYFRAME_EPSILON
      return false unless times.any? { |t| (t - boundary).abs <= KEYFRAME_EPSILON }
      boundary += grid
    end
    true
  end

  # Presentation timestamps (seconds) of keyframe packets within the first
  # `window` seconds, sorted ascending.
  def self.keyframe_times(path, window)
    command = [
      FFMPEG.ffprobe_binary,
      "-loglevel", "error",
      "-select_streams", "v:0",
      "-read_intervals", "%+#{window}",
      "-show_entries", "packet=pts_time,flags",
      "-of", "csv=p=0",
      path
    ]

    stdout, _stderr, _status = Open3.capture3(*command)
    stdout.each_line.filter_map do |line|
      pts, flags = line.strip.split(",", 2)
      next unless flags&.include?("K")
      next if pts.blank? || pts == "N/A"
      pts.to_f
    end.sort
  end
end
