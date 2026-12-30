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

  test "a long film's seek-bar previews come from its keyframes, and fill the sheet" do
    # Keyframes 20 seconds apart, so there are fewer of them than tiles
    video = film("-f", "lavfi", "-i", "testsrc=size=160x90:rate=1:duration=1300", "-pix_fmt", "yuv420p", "-g", "20", "-preset", "ultrafast")
    commands = commands_of { GenerateSpriteService.new(video: video).start }
    assert_includes commands.sole, "-skip_frame"

    sheet = Vips::Image.new_from_buffer(video.sprite_image.download, "")
    grid = sheet.width / 160
    assert_equal 12, grid
    # A tile that was never filled is black
    last = sheet.crop((grid - 1) * 160, (grid - 1) * sheet.height / grid, 160, sheet.height / grid)
    assert_operator last.avg, :>, 40
    assert_equal grid * grid, video.sprite_vtt.download.scan("-->").size
  end

  test "seek-bar previews use every frame if the keyframes aren't enough" do
    video = film("-f", "lavfi", "-i", "testsrc=size=160x90:rate=1:duration=1300", "-pix_fmt", "yuv420p", "-preset", "ultrafast")
    commands = commands_of(failing: "-skip_frame") { GenerateSpriteService.new(video: video).start }
    assert_equal 2, commands.size
    assert_predicate video.sprite_vtt, :attached?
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

  def probe(attachment, entries)
    attachment.open { |file| IO.popen(["ffprobe", "-v", "error", "-show_entries", entries, "-of", "csv=p=0", file.path], &:read).strip }
  end

  # The ffmpeg commands that were run. One with the failing option isn't, and fails.
  def commands_of(failing: nil)
    commands = []
    run = FfmpegCommand.method(:run)
    FfmpegCommand.define_singleton_method(:run) do |*arguments, **options|
      commands << arguments
      raise FfmpegCommand::Error, "No" if arguments.include?(failing)

      run.call(*arguments, **options)
    end
    yield
    commands
  ensure
    FfmpegCommand.define_singleton_method(:run, run)
  end
end
