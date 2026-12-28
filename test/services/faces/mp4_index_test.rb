require "test_helper"

class Faces::Mp4IndexTest < ActiveSupport::TestCaseWithoutFixtures
  URL = "http://films.test/film.mp4"
  # A keyframe every 2 seconds, so these fall after the ones at 0, 4 and 8
  MOMENTS = [1.5, 5.5, 9.5].freeze

  setup do
    @dir = Dir.mktmpdir
    @downloaded = []
    @video = Video.new(path: "film.mp4", library: Library.new(name: "Films", kind: "http", path: "http://films.test/"))
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "reads the keyframe before each moment" do
    serve(film("-movflags", "+faststart"))

    index = Faces::Mp4Index.open(@video, MOMENTS)
    frames = MOMENTS.map { |at| index.read(at) }

    assert_equal [0.0, 4.0, 8.0], frames.map { |at, _| at.round(2) }
    frames.each { |at, jpeg| assert_equal frame_from(@film, at), jpeg, at }
  ensure
    index&.close
  end

  test "downloads the index once, and otherwise only those keyframes" do
    serve(film("-movflags", "+faststart"))

    index = Faces::Mp4Index.open(@video, MOMENTS)
    MOMENTS.each { |at| index.read(at) }

    assert_operator @downloaded.sum(&:size), :<, File.size(@film) / 3
    assert_equal @downloaded.uniq, @downloaded
  ensure
    index&.close
  end

  test "finds an index at the end of the file" do
    serve(film)

    index = Faces::Mp4Index.open(@video, MOMENTS)

    assert_equal frame_from(@film, 4.0), index.read(5.5).last
  ensure
    index&.close
  end

  test "gives a keyframe only to the first moment that falls after it" do
    serve(film)

    index = Faces::Mp4Index.open(@video, [4.5, 5.5])

    assert index.read(4.5)
    assert_nil index.read(5.5)
  ensure
    index&.close
  end

  test "a file it can't use is left to FFmpeg" do
    serve(film("-movflags", "frag_keyframe+empty_moov"))
    assert_nil Faces::Mp4Index.open(@video, MOMENTS)

    File.binwrite(@film, "not a film" * 100)
    assert_nil Faces::Mp4Index.open(@video, MOMENTS)

    @video.path = "film.mkv"
    assert_nil Faces::Mp4Index.open(@video, MOMENTS)
  end

  test "a lost connection is an unreadable frame" do
    serve(film)
    index = Faces::Mp4Index.open(@video, MOMENTS)

    stub_request(:get, URL).to_timeout
    assert_raises(Faces::FrameScan::FrameUnavailable) { index.read(1.5) }
    assert_nil Faces::Mp4Index.open(@video, MOMENTS)
  ensure
    index&.close
  end

  test "leaves no files behind" do
    serve(film)
    before = Dir.children(Dir.tmpdir)

    Faces::Mp4Index.open(@video, MOMENTS).close
    stub_request(:get, URL).to_timeout
    Faces::Mp4Index.open(@video, MOMENTS)

    assert_empty (Dir.children(Dir.tmpdir) - before).grep(/\Afilm/)
  end

  private

  def film(*options)
    @film = File.join(@dir, "film.mp4")
    system("ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=size=320x180:rate=24:duration=12",
      "-c:v", "libx264", "-preset", "ultrafast", "-bf", "2", "-g", "48", "-pix_fmt", "yuv420p", *options, @film, exception: true)
    @film
  end

  def frame_from(path, at)
    Faces::FrameScan.grab(path, at: at)
  end

  def serve(path)
    stub_request(:head, URL).to_return { {status: 200, headers: {"Content-Length" => File.size(path)}} }
    stub_request(:get, URL).to_return do |request|
      first, last = request.headers["Range"].scan(/\d+/).map(&:to_i)
      @downloaded << (first..last)
      {status: 206, body: File.binread(path, last - first + 1, first)}
    end
  end
end
