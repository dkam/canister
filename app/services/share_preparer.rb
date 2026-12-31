# Makes what a shared link needs: the picture and the small copy of the video for its
# preview card, and an MP4 of the video if the file itself may not play everywhere.
class SharePreparer
  # Messages downloads the picture and the video of a card, up to 10 MB together
  # (Apple's TN3156)
  PREVIEW_BYTES = 8.megabytes
  # A longer video would look poor at that size, so its card plays only the beginning
  WHOLE_SECONDS = 120
  BEGINNING_SECONDS = 30
  PICTURE_WIDTH = 1280

  # Every browser and phone plays these
  CONTAINERS = %w[.mp4 .m4v .mov].freeze
  AUDIO_CODECS = [nil, "", "aac", "mp3"].freeze

  def initialize(share)
    @share = share
    @video = share.video
  end

  # Returns false if the link was removed in the meantime
  def prepare
    @video.probe!

    Dir.mktmpdir("canister_share") do |dir|
      files = {picture: "picture.jpg", preview: "preview.mp4", converted: "video.mp4"}.transform_values { |name| File.join(dir, name) }
      if plays_anywhere?
        files.delete(:converted)
      else
        convert(files[:converted])
        # The rest is made from this, so a remote file is only read once
        @input = files[:converted]
      end
      take_picture(files[:picture])
      make_preview(files[:preview])
      next false unless Share.exists?(@share.id)

      files.each do |name, path|
        type = (name == :picture) ? "image/jpeg" : "video/mp4"
        File.open(path) { |file| @share.public_send(name).attach(io: file, filename: File.basename(path), content_type: type) }
      end
      true
    end
  end

  private

  def input
    @input ||= @video.transcoded? ? @video.transcode_path : @video.ffmpeg_input
  end

  # A file on somebody else's server is copied as well, so that people with the link don't
  # depend on it, or load it
  def plays_anywhere?
    return true if @video.transcoded?

    @video.local? && CONTAINERS.include?(File.extname(@video.source_path).downcase) &&
      AUDIO_CODECS.include?(@video.audio_codec) && picture_plays_anywhere?
  end

  # H.264 can also hold 10-bit pictures, which few browsers show
  def picture_plays_anywhere?
    @video.video_codec == "h264" && %w[yuv420p yuvj420p].include?(pixel_format)
  end

  def pixel_format
    @pixel_format ||= Open3.capture2(FFMPEG.ffprobe_binary, "-v", "error", "-select_streams", "V:0",
      "-show_entries", "stream=pix_fmt", "-of", "default=nw=1:nk=1", input).first.lines.first.to_s.strip
  end

  # The file's own title and chapters are left out. They may say more than was meant to be shared.
  def convert(path)
    run("-i", input, "-map", "0:V:0", "-map", "0:a:0?", *VideoEncoder.video_opts(copy: picture_plays_anywhere?),
      "-c:a", "aac", "-b:a", "160k", "-ac", "2", "-map_metadata", "-1", "-map_chapters", "-1",
      "-movflags", "+faststart", "-f", "mp4", path)
  end

  def take_picture(path)
    picked = @video.picture_seconds
    picked = nil if picked && picked >= duration
    run("-ss", (picked || duration * 0.2).to_s, "-i", input, "-map", "0:V:0", "-frames:v", "1",
      "-vf", "scale='min(#{PICTURE_WIDTH},iw)':-2,format=yuvj420p", "-q:v", "3", path)
  end

  def make_preview(path)
    length = (duration.positive? && duration <= WHOLE_SECONDS) ? duration : BEGINNING_SECONDS
    # The encoder may overrun by what its buffer holds, which is two seconds' worth
    total = PREVIEW_BYTES * 8 / (length + 2) / 1000 * 0.95
    rate = (total - 96).clamp(200, 2500).round
    side = (rate >= 1200) ? 720 : 480

    run("-t", length.to_s, "-i", input, "-map", "0:V:0", "-map", "0:a:0?",
      "-vf", "scale=w='if(gte(iw,ih),-2,min(#{side},iw))':h='if(gte(iw,ih),min(#{side},ih),-2)'", "-fpsmax", "30",
      "-c:v", "libx264", "-preset", "medium", "-crf", "23", "-maxrate", "#{rate}k", "-bufsize", "#{rate * 2}k",
      "-pix_fmt", "yuv420p", "-threads", "4", "-c:a", "aac", "-b:a", "96k", "-ac", "2",
      "-map_metadata", "-1", "-map_chapters", "-1", "-movflags", "+faststart", "-f", "mp4", path)
  end

  def duration = @video.duration.to_f

  def run(*arguments, path)
    failure = "Couldn't prepare #{@video.path} for sharing"
    FfmpegCommand.run(*arguments, path, failure: failure, hide: {input => @video.source_path})
    raise FfmpegCommand::Error, "#{failure}: ffmpeg made nothing" unless File.size?(path)
  end
end
