require "vips"

class GenerateSpriteService
  THUMB_WIDTH = 160

  # Duration-scaled thumbnail count (mirrors Stash's sprite generator): aim for one
  # thumbnail per TARGET_INTERVAL seconds, clamp to [MIN, MAX], then snap up to a
  # perfect square so the grid fills completely. Short clips stay lush; long videos
  # get usable scrub resolution without an enormous sheet.
  TARGET_INTERVAL = 10.0
  MIN_SPRITES = 81   # legacy default (9x9)
  MAX_SPRITES = 400  # cap sheet size (<=20x20)

  # From this many seconds, the pictures are keyframes. That's many times faster, so a
  # restart costs little although the job starts again. A picture can be a few seconds
  # early, which would show in a shorter video.
  KEYFRAMES_FROM = 20 * 60

  # Going straight to a keyframe takes a fraction of a second, even over a network. A
  # file with no index has to be read up to it each time, and then reading the whole
  # film once is quicker. So stop when they take longer than this many seconds each,
  # after allowing for a slow start.
  SECONDS_PER_SEEK = 2
  SLOW_START = 20

  def initialize(video:)
    @video = video
  end

  def start
    return if @video.sprite_image.attached? && @video.sprite_vtt.attached?

    @video.probe! unless @video.probed?
    return unless @video.duration&.positive?

    Rails.logger.info("Generating sprite for #{@video.path}")

    grid     = sprite_grid(@video.duration)
    count    = grid * grid
    interval = @video.duration / count

    Dir.mktmpdir("canister_sprite") do |tmpdir|
      sprite_path = File.join(tmpdir, "sprite.jpg")
      generate_sprite_sheet(sprite_path, interval, grid)
      thumb_height = detect_thumb_height(sprite_path, grid)

      vtt_content = generate_vtt(interval, count, grid, thumb_height)

      @video.sprite_image.attach(
        io: File.open(sprite_path),
        filename: "sprite_#{@video.id}.jpg",
        content_type: "image/jpeg"
      )

      @video.sprite_vtt.attach(
        io: StringIO.new(vtt_content),
        filename: "sprite_#{@video.id}.vtt",
        content_type: "text/vtt"
      )

      Rails.logger.info("Created sprite for #{@video.path}")
    end

    @video
  end

  private

  # Columns == rows: snap the clamped count up to the next perfect square, then
  # cap it to what the source can actually supply (see #frame_budget_grid).
  def sprite_grid(duration)
    count = (duration / TARGET_INTERVAL).ceil.clamp(MIN_SPRITES, MAX_SPRITES)
    grid = Math.sqrt(count).ceil
    [grid, frame_budget_grid].min.clamp(1, grid)
  end

  # Largest square grid whose tile count doesn't exceed the video's distinct
  # frames. Without this, a sub-5-second or low-framerate clip has fewer than
  # MIN_SPRITES frames, so ffmpeg repeats frames to fill the grid and the sheet
  # fills with duplicate tiles. Snap *down* so grid*grid stays within budget.
  # Returns the MAX_SPRITES grid (effectively no cap) when the framerate is
  # unknown — we can't tell, so assume a normal-length video.
  def frame_budget_grid
    return Math.sqrt(MAX_SPRITES).ceil unless @video.framerate&.positive?

    available = (@video.duration * @video.framerate).floor
    Math.sqrt(available).floor
  end

  # Tries the ways to make the sheet, the one that reads least first
  def generate_sprite_sheet(output_path, interval, grid)
    ways = [-> { tile_frames(output_path, interval, grid) }]
    if @video.duration >= KEYFRAMES_FROM
      ways.unshift(-> { tile_frames(output_path, interval, grid, only: %w[-skip_frame nokey]) })
      # Opening a remote file hundreds of times would download its start each time. The
      # system remembers that of a local file, or one on a network share.
      ways.unshift(-> { tile_seeks(output_path, interval, grid) }) if @video.local?
    end

    begin
      ways.shift.call
    rescue FfmpegCommand::Error => e
      raise if ways.empty?

      Rails.logger.warn("#{e.message}. Trying another way...")
      retry
    end
  end

  # Goes straight to the keyframe before the middle of each tile's time, so most of the
  # film is never read. That's what takes the time when it's on a network share.
  def tile_seeks(output_path, interval, grid)
    count = grid * grid
    started = now
    Dir.mktmpdir("canister_tiles") do |dir|
      count.times do |i|
        left = SLOW_START + (i + 1) * SECONDS_PER_SEEK - (now - started)
        raise FfmpegCommand::Error, "Finding keyframes in #{@video.path} is slow" unless left.positive?

        tile = File.join(dir, "#{i}.jpg")
        grab_keyframe(tile, (i + 0.5) * interval, timeout: left)
        next if File.size?(tile)
        raise FfmpegCommand::Error, "No keyframes at the start of #{@video.path}" if i.zero?

        # Such as when the sound goes on after the picture
        FileUtils.cp(File.join(dir, "#{i - 1}.jpg"), tile)
      end

      FfmpegCommand.run("-start_number", "0", "-i", File.join(dir, "%d.jpg"), "-vf", "tile=#{grid}x#{grid}",
        "-frames:v", "1", "-qscale:v", "5", output_path, failure: "Couldn't put together the seek-bar previews of #{@video.path}")
    end
  end

  # One thread, because each extra one reads another frame before it gives the first
  def grab_keyframe(path, at, timeout:)
    FfmpegCommand.run("-threads", "1", "-noaccurate_seek", "-ss", at.to_s, "-i", @video.ffmpeg_input, "-map", "0:V:0",
      "-frames:v", "1", "-fps_mode", "passthrough", "-vf", "scale=#{THUMB_WIDTH}:-2", "-qscale:v", "2", path,
      failure: "Couldn't read #{@video.path} at #{at.round}s", timeout: timeout)
  end

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Single ffmpeg pass: sample one frame per interval, scale to thumb width, tile
  # into a grid x grid sheet. No frame store, no ImageMagick.
  #
  # tpad repeats the last frame, for a tile after the last keyframe
  def tile_frames(output_path, interval, grid, only: [])
    input = @video.ffmpeg_input
    FfmpegCommand.run(*only, "-i", input, "-map", "0:V:0",
      "-vf", "fps=1/#{interval},scale=#{THUMB_WIDTH}:-2,tpad=stop_mode=clone:stop=2,tile=#{grid}x#{grid}",
      "-frames:v", "1", "-qscale:v", "5", output_path,
      failure: "Couldn't make the seek-bar previews of #{@video.path}", hide: {input => @video.source_path})
  end

  # Derive per-thumb height from the finished sheet (rows == grid).
  def detect_thumb_height(sprite_path, grid)
    output = `ffprobe -v quiet -select_streams v:0 -show_entries stream=height -of csv=p=0 #{Shellwords.escape(sprite_path)} 2>/dev/null`.strip
    return 90 if output.empty?

    (output.to_i.to_f / grid).round
  end

  def generate_vtt(interval, count, grid, thumb_height)
    lines = ["WEBVTT", ""]

    count.times do |i|
      start_time = i * interval
      end_time = (i + 1) * interval
      col = i % grid
      row = i / grid
      x = col * THUMB_WIDTH
      y = row * thumb_height

      lines << format_vtt_time(start_time) + " --> " + format_vtt_time(end_time)
      lines << "../sprite#xywh=#{x},#{y},#{THUMB_WIDTH},#{thumb_height}"
      lines << ""
    end

    lines.join("\n")
  end

  def format_vtt_time(seconds)
    hours = (seconds / 3600).to_i
    minutes = ((seconds % 3600) / 60).to_i
    secs = seconds % 60
    format("%02d:%02d:%06.3f", hours, minutes, secs)
  end
end
