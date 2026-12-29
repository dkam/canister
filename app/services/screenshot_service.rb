require "streamio-ffmpeg"
require "vips"

class ScreenshotService
  # Generate a screenshot and attach it to a Screenshot model via ActiveStorage
  def self.generate(video, seconds: nil, width: nil)
    picture = video.backend.picture(video.source_path) if seconds.nil? && video.library
    return attach(video, StringIO.new(picture), "picture.jpg") if picture

    video.probe! unless video.probed?
    return unless video.duration

    seconds ||= video.duration * 0.2

    ffmpeg_path = video.ffmpeg_input
    movie = FFMPEG::Movie.new(ffmpeg_path)
    width ||= movie.width

    Tempfile.create(["screenshot", ".jpg"]) do |tmp|
      transcoder_options = { input_options: { v: "quiet", ss: seconds.to_s } }
      options = { screenshot: true, quality: 2, custom: %W[-vf scale=#{width}:-1] }
      movie.transcode(tmp.path, options, transcoder_options)

      attach(video, File.open(tmp.path), "screenshot_#{(seconds * 1000).to_i}ms.jpg", timecode: seconds)
    end
  end

  # timecode: nil for a picture that isn't known to be from the video
  def self.attach(video, io, filename, timecode: nil)
    screenshot = video.screenshots.build(timecode: timecode)
    screenshot.image.attach(io: io, filename: filename, content_type: "image/jpeg")
    screenshot.save!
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
