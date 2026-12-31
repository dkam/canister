require "test_helper"

class DownloadConversionTest < ActiveSupport::TestCase
  setup do
    @dir = Dir.mktmpdir
    @video = videos(:video)
    @originals = Pathname(@dir).join("originals").tap(&:mkpath)
  end

  teardown { FileUtils.rm_rf(@dir) }

  # Converted files go in a folder of the test's own
  def run(...) = Dir.mktmpdir { |folder| stub_const(Canister, :TRANSCODE_DIRECTORY, folder) { super } }

  def original(name = "film.mkv", *options, source: "testsrc2=size=1280x720:rate=24:duration=4")
    subtitles = @originals.join("words.srt").tap { |file| file.write("1\n00:00:01,000 --> 00:00:03,000\nHello\n") }
    path = @originals.join(name)
    system("ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", source, "-f", "lavfi", "-i", "sine=440:duration=4", "-f", "lavfi", "-i", "sine=880:duration=4",
      "-i", subtitles.to_s, "-map", "0", "-map", "1", "-map", "2", "-map", "3", "-c:v", "libx264", "-preset", "ultrafast", "-c:a", "aac", "-c:s", "srt",
      "-metadata:s:a:0", "language=eng", "-metadata:s:a:1", "language=jpn", "-metadata:s:s:0", "language=nor", *options, path.to_s, exception: true)
    probed = ProbeVideoJob.ffprobe(path.to_s, timeout: 30)
    @video.update_columns(library_id: nil, path: path.to_s, duration: 4, bitrate: 9_000_000, tracks: probed[:tracks])
    path
  end

  def conversion(bitrate: 2_000_000, **options) = DownloadConversion.new(@video, bitrate: bitrate, **options)

  def convert(**options)
    conversion(**options).tap do |made|
      made.start
      @sent = made.each_chunk.to_a.join
      assert_equal made.path.binread, @sent
    end
  end

  def streams(made, entries = "codec_name")
    `ffprobe -v error -show_entries stream=#{entries}:stream_tags=language -of csv=p=0 #{made.path}`.lines.map(&:strip)
  end

  test "sends a smaller MP4 with the chosen sound and the subtitles, while it's made" do
    original
    made = convert(audio: 2)
    assert_equal ["h264,und", "aac,jpn", "mov_text,nor"], streams(made)
    assert_equal "1280x720", size(made)
    assert_in_delta 4, ProbeVideoJob.ffprobe(made.path.to_s, timeout: 30)[:duration].to_f, 0.3
    assert_equal ["h264,und", "aac,eng", "mov_text,nor"], streams(convert)
  end

  def size(made) = `ffprobe -v error -select_streams v -show_entries stream=width,height -of csv=p=0:s=x #{made.path}`.strip

  test "the picture is as big as the quality is good for, and never bigger than it was" do
    original
    assert_equal %w[1280x720 854x480 640x360], [8_000_000, 1_000_000, 420_000].map { |bitrate| size(convert(bitrate: bitrate)) }
    original("phone.mkv", source: "testsrc2=size=1080x1920:rate=24:duration=4")
    assert_equal "480x854", size(convert(bitrate: 1_000_000))
  end

  test "stays under the limit" do
    original(source: "testsrc2=size=1280x720:rate=24:duration=4,noise=alls=60:allf=t")
    made = convert(bitrate: 1_500_000)
    assert_operator made.path.size * 8 / 4, :<, 1_500_000 * 1.6, "a short film can use up its whole buffer at once"
  end

  test "HDR becomes ordinary colours" do
    original("hdr.mkv", "-c:v", "libx265", "-pix_fmt", "yuv420p10le", "-x265-params", "log-level=error:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc")
    assert_equal "h264,yuv420p,bt709,bt709,bt709", streams(convert, "codec_name,pix_fmt,color_space,color_transfer,color_primaries").first.delete_suffix(",und")
  end

  test "two phones share a conversion, and a second try gets what's there" do
    original
    first, second = Array.new(2) { conversion }
    first.start
    second.start
    assert_equal 1, DownloadConversion.folder.glob("*.lock").size
    readers = [first, second].map { |made| Thread.new { made.each_chunk.to_a.join } }
    assert_equal 1, readers.map(&:value).uniq.size

    made_at = first.path.stat.ino
    third = conversion.tap(&:start)
    assert_predicate third, :finished?
    assert_equal made_at, third.path.stat.ino
  end

  test "another original isn't mistaken for this one" do
    path = original
    before = conversion.version
    File.binwrite(path, "something else")
    assert_not_equal before, conversion.version
    assert_not_equal conversion.version, conversion(bitrate: 3_000_000).version
  end

  test "says why it can't be done" do
    File.binwrite(original, "not a video")
    # The report comes from the thread that waits for ffmpeg, which assert_error_reported can't see
    reports = Queue.new
    subscriber = Object.new.tap { |object| object.define_singleton_method(:report) { |error, **| reports << error } }
    Rails.error.subscribe(subscriber)
    assert_raises(DownloadConversion::Error) { conversion.start }
    assert_match(/Couldn't convert .*Invalid data/m, reports.pop(timeout: 5).message)
    sleep 0.1 while conversion.running?
    assert_empty DownloadConversion.folder.glob("*.{mp4,part}")
  ensure
    Rails.error.unsubscribe(subscriber)
  end

  test "one that stops halfway is cut off, not ended" do
    original(source: "testsrc2=size=1920x1080:rate=60:duration=60")
    made = conversion
    made.start
    chunks = made.each_chunk
    chunks.next
    Process.kill(:TERM, `pgrep -f #{made.version}`.split.first.to_i)
    assert_raises(DownloadConversion::Error) { loop { chunks.next } }
    assert_not made.finished?
  end

  test "tidying keeps what was downloaded lately, up to a size" do
    DownloadConversion.folder.mkpath
    files = {"old" => 8.days, "older" => 3.days, "newer" => 2.days, "now" => 1.minute}.to_h do |name, age|
      file = DownloadConversion.folder.join("#{name}.mp4")
      file.binwrite("x" * 10)
      FileUtils.touch(file, mtime: age.ago.to_time)
      [name, file]
    end
    stub_const(DownloadConversion, :MOST_BYTES, 20) { DownloadConversion.tidy }
    assert_equal %w[newer now], files.select { |_, file| file.exist? }.keys
    stub_const(DownloadConversion, :MOST_BYTES, 1) { DownloadConversion.tidy }
    assert_equal %w[now], files.select { |_, file| file.exist? }.keys, "one that's being downloaded stays"
  end

  test "what a dead conversion left goes, and one that's running stays" do
    DownloadConversion.folder.mkpath
    paths = %w[dead alive].index_with { |name| %w[lock part].map { |type| DownloadConversion.folder.join("#{name}.#{type}").tap { |file| file.binwrite("x"); FileUtils.touch(file, mtime: 1.hour.ago.to_time) } } }
    File.open(paths["alive"].first) do |lock|
      lock.flock(File::LOCK_EX)
      DownloadConversion.tidy
    end
    assert_equal [false, true], paths.values.map { |files| files.all?(&:exist?) }
  end

  test "they go with the video" do
    DownloadConversion.folder.mkpath
    file = DownloadConversion.folder.join("#{@video.id}-abc.mp4").tap { |path| path.binwrite("x") }
    @video.destroy!
    assert_not file.exist?
  end
end
