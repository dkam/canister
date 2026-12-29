# Cuts the short silent clip that stands for a marker on the markers page
class GenerateMarkerClipService
  # How much to show of a marker with no end, and the most of one that has
  SPOT_SECONDS = 10
  MAX_SECONDS = 20
  WIDTH = 640

  def initialize(marker:)
    @marker = marker
    @video = marker.video
  end

  def start
    seconds, end_seconds = @marker.seconds, @marker.end_seconds

    Dir.mktmpdir("canister_marker") do |dir|
      path = File.join(dir, "clip.mp4")
      cut(path, from: clip_start, length: clip_length)

      # Moved while this was running, so another job is on its way with the right clip
      @marker.reload
      return unless [@marker.seconds, @marker.end_seconds] == [seconds, end_seconds]

      File.open(path) do |file|
        @marker.clip.attach(io: file, filename: "marker_#{@marker.id}.mp4", content_type: "video/mp4")
      end
    end
  end

  private

  # A marker dropped as the video finished still gets its last second
  def clip_start
    latest = @video.duration ? [@video.duration.to_f - 1, 0].max : Float::INFINITY
    [@marker.seconds.to_f, latest].min
  end

  def clip_length
    return SPOT_SECONDS unless @marker.end_seconds

    [(@marker.end_seconds - @marker.seconds).to_f, MAX_SECONDS].min
  end

  def cut(path, from:, length:)
    input = @video.ffmpeg_input
    output, status = Open3.capture2e(
      "ffmpeg", "-v", "error", "-nostdin", "-y",
      "-ss", from.to_s, "-t", length.to_s, "-i", input,
      "-map", "0:v:0", "-c:v", "libx264", "-preset", "medium", "-crf", "24", "-pix_fmt", "yuv420p",
      "-vf", "scale='min(#{WIDTH},iw)':-2", "-threads", "4", "-an", "-movflags", "+faststart", path
    )
    return if status.success? && File.size?(path)

    raise "Couldn't cut a clip for marker #{@marker.id}: #{@video.redact_ffmpeg_input(output, input: input).strip}"
  end
end
