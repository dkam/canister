# Cuts a stretch out of a video into an MP4
class VideoCutter
  class Error < StandardError; end

  # 0:V:0 is the first video that isn't a cover picture. options are ffmpeg's, for the output
  def self.cut(video, to:, from:, length:, options:)
    input = video.ffmpeg_input
    output, status = Open3.capture2e(
      "ffmpeg", "-v", "error", "-nostdin", "-y",
      "-ss", from.to_s, "-t", length.to_s, "-i", input,
      "-map", "0:V:0", *options, "-movflags", "+faststart", "-f", "mp4", to
    )
    return if status.success? && File.size?(to)

    raise Error, "Couldn't cut #{video.path} at #{from}: #{video.redact_ffmpeg_input(output, input: input).strip}"
  end
end
