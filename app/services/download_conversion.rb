require "open3"

# A smaller copy of a video, for an app that downloads it at a lower quality. ffmpeg starts
# when the app asks for the file, which is sent as it's made. It then stays for a while,
# because an app whose download is cut off starts again from the beginning.
#
# ffmpeg holds a lock on a file beside its output for as long as it runs. That's how any
# process can tell a conversion under way from one that died with its web server.
class DownloadConversion
  Error = Class.new(StandardError)

  # In TRANSCODE_PATH, because they're large
  FOLDER = "downloads"
  KEPT_FOR = 1.week
  MOST_BYTES = (ENV.fetch("CANISTER_DOWNLOADS_MAX_SIZE_GB", "20").to_f * 1.gigabyte).to_i
  # A phone may come back after losing its connection. After this long it isn't going to.
  GIVEN_UP = 30.minutes

  BITRATES = 250_000..100_000_000
  # The most lines worth showing at a bitrate, highest first
  LINES = {4_000_000 => 1080, 1_500_000 => 720, 600_000 => 480, 0 => 360}.freeze
  # Subtitles that are text, which an MP4 can hold. Those that are pictures are left out.
  TEXT_SUBTITLES = %w[subrip srt ass ssa webvtt mov_text text].freeze
  # How HDR10, Dolby Vision that falls back to it, and HLG keep their brightness
  HDR = %w[smpte2084 arib-std-b67].freeze

  CHUNK = 64 * 1024
  POLL = 0.2

  class << self
    def folder = Pathname(Canister::TRANSCODE_DIRECTORY).join(FOLDER)

    # Apps take a file that's within the limit as it is. One with no known bitrate may not be.
    def needed?(video, bitrate) = bitrate.to_i.positive? && !video.bitrate.to_i.between?(1, bitrate.to_i)

    def subtitles(video) = video.tracks.to_a.select { |track| track["type"] == "subtitle" && TEXT_SUBTITLES.include?(track["codec"]) }

    # The audio track with this number, or else the one that players start with
    def audio(video, index = nil)
      tracks = video.tracks.to_a.select { |track| track["type"] == "audio" }
      tracks.find { |track| track["index"] == index } || tracks.find { |track| track["default"] } || tracks.first
    end

    # The picture's own length. The file's can be seconds more, because newer versions of
    # ffmpeg make the last subtitle too long.
    def picture_duration(path) = probe(path.to_s, "V:0", "duration", timeout: 60).to_f

    # One detail of a stream. What ffprobe complains about can have the file's address in it.
    def probe(input, stream, detail, timeout: 30)
      output, = Open3.capture3("timeout", "-s", "KILL", timeout.to_s, FFMPEG.ffprobe_binary, "-v", "error", "-select_streams", stream,
        "-show_entries", "stream=#{detail}", "-of", "default=nw=1:nk=1", input)
      output.lines.first.to_s.strip
    end

    # Deletes what nobody has downloaded for a while, and the oldest if there's too much
    def tidy
      files = folder.glob("*.mp4").filter_map { |path| [path, path.stat] rescue nil }.sort_by { |_, stat| stat.mtime }
      total = files.sum { |_, stat| stat.size }
      files.each do |path, stat|
        next unless stat.mtime < KEPT_FOR.ago || total > MOST_BYTES
        next if stat.mtime > GIVEN_UP.ago

        path.delete
        total -= stat.size
      rescue Errno::ENOENT
        # Already gone
      end

      folder.glob("*.lock").each { |lock| delete_leftovers(lock) }
    end

    def delete_for(video) = folder.glob("#{video.id}-*").each { |path| FileUtils.rm_f(path) }

    private

    # What a conversion that stopped halfway left behind
    def delete_leftovers(path)
      File.open(path, "r") do |lock|
        next unless lock.mtime < GIVEN_UP.ago && lock.flock(File::LOCK_EX | File::LOCK_NB)

        FileUtils.rm_f([path.sub_ext(".part"), path.sub_ext(".log"), path])
      end
    rescue Errno::ENOENT
      # Already gone
    end
  end

  attr_reader :version

  def initialize(video, bitrate:, audio: nil)
    @video = video
    @bitrate = bitrate.to_i.clamp(BITRATES)
    @audio = self.class.audio(video, audio)
    # Another file, once the original changes
    @version = Digest::SHA256.hexdigest([video.original_file_version, @bitrate, @audio&.fetch("index")].join("/")).first(32)
  end

  def path = file("mp4")

  def finished? = path.exist?

  # Starts ffmpeg unless it's running or done, and waits for the beginning of the file, so
  # that a video that can't be converted gets an error for an answer
  def start(wait: 60)
    return FileUtils.touch(path) if finished?

    launch
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + wait
    until finished? || part.size?.to_i.positive?
      raise Error, reason unless running?
      raise Error, "ffmpeg made nothing in #{wait} seconds" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep POLL
    end
  end

  # The file from its beginning, waiting for ffmpeg wherever it isn't ready. Raises if
  # it's never finished, so that a client doesn't take what it has for all of it.
  def each_chunk
    return enum_for(:each_chunk) unless block_given?

    open_output do |output|
      seen = nil
      loop do
        # Asked first, because the last of the file can arrive while it's being asked
        going = running?
        while (chunk = output.read(CHUNK))
          yield chunk
          seen = wanted(seen)
        end
        unless going
          break if finished? && path.stat.ino == output.stat.ino

          raise Error, "The conversion of video #{@video.id} stopped before the end"
        end
        seen = wanted(seen)
        sleep POLL
      end
    end
  end

  def running?
    File.open(lock_path) { |lock| !lock.flock(File::LOCK_SH | File::LOCK_NB) }
  rescue Errno::ENOENT
    false
  end

  private

  def file(extension) = self.class.folder.join("#{@video.id}-#{version}.#{extension}")

  def part = file("part")

  def lock_path = file("lock")

  def log_path = file("log")

  # It gets its real name when it's done, which can be between two lines of this
  def open_output(&)
    File.open(part, "rb", &)
  rescue Errno::ENOENT
    File.open(path, "rb", &)
  end

  # Says that somebody is still waiting for it, every few seconds
  def wanted(last)
    return last if last && Time.current - last < 5

    File.utime(nil, nil, lock_path) if lock_path.exist?
    Time.current
  end

  def launch
    self.class.folder.mkpath
    self.class.tidy
    lock = File.open(lock_path, File::RDWR | File::CREAT)
    # Somebody asking whether it's running holds the lock for an instant
    held = 5.times.any? { lock.flock(File::LOCK_EX | File::LOCK_NB) || (sleep(0.02) && false) }
    return lock.close if !held || finished?

    File.utime(nil, nil, lock_path)
    # A new file, so that whoever is still reading the last attempt can tell
    FileUtils.rm_f(part)
    FileUtils.touch(part)
    input = @video.ffmpeg_input
    pid = Process.spawn("nice", "-n", "10", *command(input), in: File::NULL, out: File::NULL, err: log_path.to_s, lock => lock)
    look_after(pid, lock, input)
  rescue
    lock&.close
    raise
  end

  # The lock is let go only after the file has its name
  def look_after(pid, lock, input)
    process = Process.detach(pid)
    Thread.new do
      stopped = false
      until process.join(5)
        next if stopped || lock.mtime > GIVEN_UP.ago

        stopped = true
        Process.kill(:TERM, pid)
      end
      Rails.application.executor.wrap { settle(process.value, input) } unless stopped
    rescue => e
      Rails.error.report(e, handled: true, context: {video_id: @video.id})
    ensure
      FileUtils.rm_f(part)
      lock.close
    end
  end

  def settle(status, input)
    # Its address can hold a password, and people are shown the reason
    File.write(log_path, @video.redact_ffmpeg_input(File.read(log_path).scrub, input: input))
    raise Error, "Couldn't convert #{@video.source_path} for a download: #{reason}" unless status.success?
    # ffmpeg takes a connection that was lost for the end of the file
    raise Error, "The connection was lost while #{@video.source_path} was converted for a download" if remote?(input) && short?

    File.rename(part, path)
  end

  def reason = (File.read(log_path).scrub.strip.last(500).presence if log_path.exist?) || "ffmpeg said nothing"

  def remote?(input) = input.to_s.start_with?("http")

  def short? = self.class.picture_duration(part) < @video.duration.to_f * 0.98 - 5

  def command(input)
    subtitles = self.class.subtitles(@video)
    [
      "ffmpeg", "-v", "error", "-nostdin", "-y",
      *Hls::FfmpegCommand.input_opts(input),
      *(%w[-reconnect 1 -reconnect_on_network_error 1 -reconnect_delay_max 30] if remote?(input)),
      "-i", input,
      "-map", "0:V:0", *(@audio ? ["-map", "0:#{@audio["index"]}"] : ["-map", "0:a:0?"]),
      *subtitles.flat_map { |track| ["-map", "0:#{track["index"]}"] },
      "-vf", filters(input), *video_options,
      "-c:a", "aac", "-b:a", audio_bitrate.to_s, "-ac", "2",
      "-c:s", "mov_text", "-map_chapters", "-1",
      # In pieces that play without the rest, because it's sent before the end is known
      "-movflags", "+frag_keyframe+empty_moov+default_base_moof", "-f", "mp4", part.to_s
    ]
  end

  def audio_bitrate = (@bitrate >= 1_000_000) ? 128_000 : 64_000

  # The bitrate is a limit, and quiet scenes stay under it
  def video_options
    rate = (@bitrate * 0.95).to_i - audio_bitrate
    ["-c:v", "libx264", "-preset", "veryfast", "-crf", "22", "-maxrate", rate.to_s, "-bufsize", (rate * 2).to_s,
      "-pix_fmt", "yuv420p", "-force_key_frames", "expr:gte(t,n_forced*4)"]
  end

  # Made smaller first, so that there's less to do for the colours
  def filters(input)
    lines = LINES.find { |least, _| @bitrate >= least }.last
    wide = (lines * 16 / 9.0).ceil
    box = "scale=w='if(gte(iw,ih),min(#{wide},iw),min(#{lines},iw))':h='if(gte(iw,ih),min(#{lines},ih),min(#{wide},ih))':" \
      "force_original_aspect_ratio=decrease:force_divisible_by=2"
    transfer = self.class.probe(input, "V:0", "color_transfer")
    return box unless HDR.include?(transfer)

    # Without this HDR looks grey on a screen that's given ordinary video
    [box, "zscale=tin=#{transfer}:pin=bt2020:min=bt2020nc:rin=tv:t=linear:npl=100", "format=gbrpf32le", "zscale=p=bt709",
      "tonemap=tonemap=hable:desat=0", "zscale=t=bt709:m=bt709:r=tv", "format=yuv420p"].join(",")
  end
end
