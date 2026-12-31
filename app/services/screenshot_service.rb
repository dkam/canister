require "streamio-ffmpeg"
require "vips"

class ScreenshotService
  # Generate a screenshot and attach it to a Screenshot model via ActiveStorage
  def self.generate(video, seconds: nil, width: nil)
    chosen = video.picture_seconds unless seconds
    picture = video.backend.picture(video.source_path) if seconds.nil? && chosen.nil? && video.library
    return attach(video, StringIO.new(picture), "picture.jpg", chosen: chosen) if picture

    video.probe! unless video.probed?
    return unless video.duration

    Tempfile.create(["screenshot", ".jpg"]) do |tmp|
      # A damaged film, or one that was only partly copied, may still have a start
      moments = seconds ? [seconds] : [chosen, *[0.2, 0.05, 0].map { |part| video.duration * part }].compact
      begin
        seconds = moments.shift
        grab(video, seconds, tmp.path, width: width)
      rescue FfmpegCommand::Error => e
        video.check_library_reachable
        raise if moments.empty?

        Rails.logger.warn("#{e.message}. Trying another moment...")
        retry
      end

      attach(video, File.open(tmp.path), "screenshot_#{(seconds * 1000).to_i}ms.jpg", timecode: seconds, chosen: chosen)
    end
  end

  # Finding the moment takes long if the film is damaged or has no index
  SECONDS_ALLOWED = 60

  def self.grab(video, seconds, path, width: nil)
    input = video.ffmpeg_input
    failure = "Couldn't take a picture of #{video.path} at #{seconds.round}s"
    FfmpegCommand.run("-ss", seconds.to_s, "-i", input, "-map", "0:V:0", "-frames:v", "1", "-update", "1",
      *(["-vf", "scale=#{width}:-1"] if width), "-q:v", "2", path,
      failure: failure, hide: {input => video.source_path}, timeout: SECONDS_ALLOWED)
    # ffmpeg doesn't count finding no frame as a failure
    raise FfmpegCommand::Error, "#{failure}: there's no frame there" unless File.size?(path)
  end

  # timecode: nil for a picture that isn't known to be from the video
  # chosen: the video's picture_seconds when this started
  def self.attach(video, io, filename, chosen:, timecode: nil)
    # Another frame was picked meanwhile, so another job is on its way with it
    return unless Video.where(id: video.id).pick(:picture_seconds) == chosen

    old = video.screenshots.to_a
    screenshot = video.screenshots.build(timecode: timecode)
    screenshot.image.attach(io: io, filename: filename, content_type: "image/jpeg")
    Video.transaction do
      screenshot.save!
      old.each(&:destroy!)
      video.update_columns(picture_version: screenshot.id)
    end
  end
  private_class_method :attach

  # Return raw JPEG bytes for on-demand streaming
  def self.generate_bytes(path:, seconds: nil, width: nil)
    movie = FFMPEG::Movie.new(path)
    width ||= movie.width
    unless seconds && seconds.to_i < movie.duration.to_i
      seconds = movie.duration * 0.2
    end

    escaped = Shellwords.escape(path)
    `ffmpeg -v quiet -ss #{seconds} -i #{escaped} -vframes 1 -q:v 2 -vf scale='#{width}:-1' -f image2pipe pipe:1`
  end
end
