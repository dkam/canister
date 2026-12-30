# Cuts a stretch out of a video into an MP4
class VideoCutter
  Error = FfmpegCommand::Error

  # 0:V:0 is the first video that isn't a cover picture. options are ffmpeg's, for the output
  def self.cut(video, to:, from:, length:, options:, timeout: nil)
    input = video.ffmpeg_input
    failure = "Couldn't cut #{video.path} at #{from}"
    FfmpegCommand.run("-ss", from.to_s, "-t", length.to_s, "-i", input,
      "-map", "0:V:0", *options, "-movflags", "+faststart", "-f", "mp4", to,
      failure: failure, hide: {input => video.source_path}, timeout: timeout)
    raise Error, "#{failure}: ffmpeg made nothing" unless File.size?(to)
  end
end
