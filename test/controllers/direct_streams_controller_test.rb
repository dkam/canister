require "test_helper"

class DirectStreamsControllerTest < ActionDispatch::IntegrationTest
  CONTENT = "0123456789".freeze

  setup do
    @dir = Dir.mktmpdir
    @path = File.join(@dir, "video.mp4")
    File.binwrite(@path, CONTENT)
    @video = create_video(path: @path)
  end

  teardown { FileUtils.rm_rf(@dir) }

  def create_video(**attributes)
    video = Video.new(video_codec: "h264", audio_codec: "aac", **attributes)
    video.checksums.build(checksum_type: :opensubtitles, hash_value: SecureRandom.hex(8))
    video.save!
    video
  end

  test "sends the whole file without a Range header" do
    get stream_video_path(@video)

    assert_response :ok
    assert_equal CONTENT, response.body
    assert_equal "bytes", response.headers["Accept-Ranges"]
    assert_equal "video/mp4", response.media_type
  end

  test "sends only the requested range" do
    get stream_video_path(@video), headers: {"Range" => "bytes=2-5"}

    assert_response :partial_content
    assert_equal "2345", response.body
    assert_equal "bytes 2-5/10", response.headers["Content-Range"]
    assert_equal "4", response.headers["Content-Length"]
  end

  test "caps an open-ended range" do
    size = Videos::DirectStreamsController::MAX_RANGE_BYTES + 100
    File.binwrite(@path, "x" * size)

    get stream_video_path(@video), headers: {"Range" => "bytes=0-"}

    assert_response :partial_content
    assert_equal "bytes 0-#{size - 101}/#{size}", response.headers["Content-Range"]
    assert_equal size - 100, response.body.bytesize
  end

  test "rejects a range past the end" do
    get stream_video_path(@video), headers: {"Range" => "bytes=50-"}

    assert_response :range_not_satisfiable
    assert_equal "bytes */10", response.headers["Content-Range"]
  end

  test "answers 404 when the file is gone" do
    File.delete(@path)

    get stream_video_path(@video)

    assert_response :not_found
  end

  test "relays ranges from a WebDAV library" do
    library = Library.create!(name: "Dav", path: "http://dav.test/", kind: "webdav", username: "u", password: "p")
    video = create_video(path: "clips/a b.mp4", library: library)
    stub_request(:head, "http://dav.test/clips/a%20b.mp4").to_return(headers: {"Content-Length" => "10"})
    stub_request(:get, "http://dav.test/clips/a%20b.mp4")
      .with(headers: {"Range" => "bytes=4-9"}, basic_auth: ["u", "p"])
      .to_return(status: 206, body: "456789")

    get stream_video_path(video), headers: {"Range" => "bytes=4-"}

    assert_response :partial_content
    assert_equal "456789", response.body
    assert_equal "bytes 4-9/10", response.headers["Content-Range"]
  end

  test "relays ranges from a bucket behind a loopback endpoint" do
    library = Library.create!(name: "Silo", path: "s3://movies", kind: "s3", endpoint: "http://127.0.0.1:8083",
      username: "key", password: "secret")
    video = create_video(path: "a b.mp4", library: library)
    stub_request(:head, "http://127.0.0.1:8083/movies/a%20b.mp4").to_return(headers: {"Content-Length" => "10"})
    stub_request(:get, "http://127.0.0.1:8083/movies/a%20b.mp4").with(headers: {"Range" => "bytes=4-9"})
      .to_return(status: 206, body: "456789", headers: {"Content-Length" => "6"})

    get stream_video_path(video), headers: {"Range" => "bytes=4-"}

    assert_response :partial_content
    assert_equal "456789", response.body
    assert_equal "bytes 4-9/10", response.headers["Content-Range"]
  end

  test "redirects when the backend can hand out a URL" do
    library = Library.create!(name: "Bucket", path: "http://bucket.test/", kind: "webdav")
    video = create_video(path: "a.mp4", library: library)
    url = "https://bucket.test/a.mp4?signature=abc"
    Library::WebdavBackend.class_eval { define_method(:direct_url) { |_path| url } }

    get stream_video_path(video)

    assert_redirected_to url
  ensure
    Library::WebdavBackend.remove_method(:direct_url)
  end

  test "redact_ffmpeg_input keeps credentials out of the log" do
    library = Library.new(name: "Dav", path: "http://dav.test/", kind: "webdav", username: "u", password: "secret")
    video = Video.new(path: "a.mp4", library: library)
    input = video.ffmpeg_input

    assert_equal "ffmpeg -i a.mp4 -f hls", video.redact_ffmpeg_input("ffmpeg -i #{input} -f hls", input: input)
  end
end
