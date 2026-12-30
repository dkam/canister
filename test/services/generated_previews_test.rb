require "test_helper"

# Hover and seek-bar previews, made by ffmpeg from real files
class GeneratedPreviewsTest < ActiveSupport::TestCase
  setup do
    @dir = Pathname.new(Dir.mktmpdir("previews", Rails.root.join("tmp")))
    @library = Library.create!(name: "Local", path: @dir.relative_path_from(Rails.root).to_s, kind: "local")
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "a hover preview of a 10-bit film is one that browsers can play" do
    video = film("-f", "lavfi", "-i", "testsrc=size=160x90:rate=25:duration=12", "-c:v", "libx265", "-pix_fmt", "yuv420p10le", "-x265-params", "log-level=none")
    GeneratePreviewService.new(video: video).start

    assert_equal "h264,yuv420p", probe(video.preview_clip, "stream=codec_name,pix_fmt")
    assert_in_delta 12 * GeneratePreviewService::CHUNK_DURATION, probe(video.preview_clip, "format=duration").to_f, 1
  end

  test "a hover preview leaves out the parts that have no picture" do
    video = film("-f", "lavfi", "-i", "testsrc=size=160x90:rate=25:duration=6", "-f", "lavfi", "-i", "sine=duration=24", "-pix_fmt", "yuv420p")
    GeneratePreviewService.new(video: video).start
    assert_in_delta 3 * GeneratePreviewService::CHUNK_DURATION, probe(video.preview_clip, "format=duration").to_f, 1
  end

  test "a hover preview that can't be made says what ffmpeg said" do
    video = film("-f", "lavfi", "-i", "sine=duration=12")
    error = assert_raises(VideoCutter::Error) { GeneratePreviewService.new(video: video).start }
    assert_match "matches no streams", error.message
  end

  test "a hover preview gives up on a film that takes too long to read" do
    video = film("-f", "lavfi", "-i", "testsrc=size=160x90:rate=25:duration=12", "-pix_fmt", "yuv420p")
    with_constant(GeneratePreviewService, :SECONDS_ALLOWED, 0) do
      error = assert_raises(VideoCutter::Error) { GeneratePreviewService.new(video: video).start }
      assert_match "stopped after 0s", error.message
    end
    refute_predicate video.preview_clip, :attached?
  end

  test "a film that was only partly copied gets a picture from its start" do
    video = film("-f", "lavfi", "-i", "testsrc2=size=160x90:rate=25:duration=60", "-pix_fmt", "yuv420p")
    File.truncate("#{@dir}/film.mkv", File.size("#{@dir}/film.mkv") / 10)
    ScreenshotService.generate(video)
    assert_equal 3, video.screenshots.sole.timecode.to_f

    error = assert_raises(FfmpegCommand::Error) { ScreenshotService.generate(video, seconds: 50) }
    # Newer versions of ffmpeg count it as a failure, with words of their own
    assert_match(/film.mkv at 50s(: there's no frame there| \(exit \d+\): .+)/m, error.message)
  end

  test "a picture is the film's full size" do
    video = film("-f", "lavfi", "-i", "testsrc2=size=160x90:rate=25:duration=5", "-pix_fmt", "yuv420p")
    ScreenshotService.generate(video)
    picture = Vips::Image.new_from_buffer(video.screenshots.sole.image.download, "")
    assert_equal [160, 90, 1], [picture.width, picture.height, video.screenshots.sole.timecode.to_f]
  end

  test "a long film's seek-bar previews go straight to its keyframes, and fill the sheet" do
    # Keyframes 20 seconds apart, so there are fewer of them than tiles
    video = long_film("-g", "20")
    commands = commands_of { GenerateSpriteService.new(video: video).start }
    assert_equal 144, commands.count { |command| command.include?("-noaccurate_seek") }
    assert commands.none? { |command| command.include?("-skip_frame") }
    assert_full_sheet video
  end

  test "seek-bar previews are filled when the sound goes on after the picture" do
    video = film("-f", "lavfi", "-i", "testsrc=size=160x90:rate=1:duration=1000", "-f", "lavfi", "-i", "anullsrc=r=8000:d=1300",
      "-pix_fmt", "yuv420p", "-g", "20", "-preset", "ultrafast")
    video.update_columns(duration: 1300)
    GenerateSpriteService.new(video: video).start
    assert_full_sheet video
  end

  test "seek-bar previews read the film once if finding keyframes is slow" do
    video = long_film("-g", "20")
    with_constant(GenerateSpriteService, :SLOW_START, -1000) do
      commands = commands_of { GenerateSpriteService.new(video: video).start }
      assert_includes commands.sole, "-skip_frame"
    end
    assert_full_sheet video
  end

  test "seek-bar previews of a remote film read it once" do
    video = long_film("-g", "20")
    video.define_singleton_method(:local?) { false }
    commands = commands_of { GenerateSpriteService.new(video: video).start }
    assert_includes commands.sole, "-skip_frame"
  end

  test "seek-bar previews use every frame if nothing else works" do
    video = long_film
    commands = commands_of(failing: %w[-noaccurate_seek -skip_frame]) { GenerateSpriteService.new(video: video).start }
    assert_equal 3, commands.size
    assert_predicate video.sprite_vtt, :attached?
  end

  test "a command that takes too long is stopped" do
    started = Time.current
    assert_raises(FfmpegCommand::Error) do
      FfmpegCommand.run("-re", "-f", "lavfi", "-i", "testsrc=duration=30", "-f", "null", "-", failure: "Slow", timeout: 0.5)
    end
    assert_operator Time.current - started, :<, 5
  end

  test "an error hides the address of the file" do
    error = assert_raises(FfmpegCommand::Error) do
      FfmpegCommand.run("-i", "/secret/film.mkv", "-f", "null", "-", failure: "Couldn't read film.mkv", hide: {"/secret/film.mkv" => "film.mkv"})
    end
    assert_match(/\ACouldn't read film.mkv \(exit \d+\): .*No such file/m, error.message)
    assert_no_match "secret", error.message
  end

  private

  def film(*arguments)
    assert system("ffmpeg", "-v", "error", *arguments, "#{@dir}/film.mkv")
    Video.create!(title: "Film", library: @library, path: "film.mkv").tap(&:probe!)
  end

  def long_film(*options)
    film("-f", "lavfi", "-i", "testsrc=size=160x90:rate=1:duration=1300", "-pix_fmt", "yuv420p", *options, "-preset", "ultrafast")
  end

  # A tile that was never filled is black
  def assert_full_sheet(video)
    sheet = Vips::Image.new_from_buffer(video.sprite_image.download, "")
    assert_equal [12 * 160, 12 * 90], [sheet.width, sheet.height]
    assert_operator sheet.crop(11 * 160, 11 * 90, 160, 90).avg, :>, 40
    assert_equal 144, video.sprite_vtt.download.scan("-->").size
  end

  def with_constant(owner, name, value)
    old = owner.const_get(name)
    silence_warnings { owner.const_set(name, value) }
    yield
  ensure
    silence_warnings { owner.const_set(name, old) }
  end

  def probe(attachment, entries)
    attachment.open { |file| IO.popen(["ffprobe", "-v", "error", "-show_entries", entries, "-of", "csv=p=0", file.path], &:read).strip }
  end

  # The ffmpeg commands that were run. One with a failing option isn't, and fails.
  def commands_of(failing: [])
    commands = []
    run = FfmpegCommand.method(:run)
    FfmpegCommand.define_singleton_method(:run) do |*arguments, **options|
      commands << arguments
      raise FfmpegCommand::Error, "No" if arguments.intersect?(failing)

      run.call(*arguments, **options)
    end
    yield
    commands
  ensure
    FfmpegCommand.define_singleton_method(:run, run)
  end
end
