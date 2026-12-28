require "test_helper"

class CleanServiceTest < ActiveSupport::TestCase
  WEBDAV = "http://dav.test/"

  setup do
    @dir = Pathname.new(Dir.mktmpdir("clean", Rails.root.join("tmp")))
    @local = Library.create!(name: "Local clean", path: "/#{@dir.relative_path_from(Rails.root)}", kind: "local")
    @remote = Library.create!(name: "Remote clean", path: WEBDAV, kind: "webdav")
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "removes only the videos whose local file is gone" do
    @dir.join("kept.mp4").write("x")
    kept = video(@local, "kept.mp4")
    gone = video(@local, "gone.mp4")

    clean

    assert Video.exists?(kept.id)
    refute Video.exists?(gone.id)
  end

  test "removes images whose file is gone, in a library holding only images" do
    @dir.join("kept.png").write("x")
    kept = media(Image, @local, "kept.png")
    gone = media(Image, @local, "gone.png")

    clean

    assert Image.exists?(kept.id)
    refute Image.exists?(gone.id)
  end

  test "keeps videos when a local volume is unmounted" do
    video = video(@local, "clip.mp4")

    clean # empty mount point
    assert Video.exists?(video.id)

    FileUtils.rm_rf(@dir)
    clean
    assert Video.exists?(video.id)
  end

  test "removes a remote video only on a clear not found" do
    root_responds(entries: 2)
    videos = {200 => true, 404 => false, 410 => false, 401 => true, 503 => true}.map do |status, kept|
      stub_request(:head, "#{WEBDAV}#{status}.mp4").to_return(status: status)
      [video(@remote, "#{status}.mp4"), status, kept]
    end
    stub_request(:head, "#{WEBDAV}slow.mp4").to_timeout
    videos << [video(@remote, "slow.mp4"), "timeout", true]

    clean

    videos.each { |video, status, kept| assert_equal kept, Video.exists?(video.id), status.to_s }
  end

  test "keeps remote videos when the library root is down or empty" do
    stub_request(:head, "#{WEBDAV}clip.mp4").to_return(status: 404)
    video = video(@remote, "clip.mp4")

    stub_request(:propfind, WEBDAV).to_timeout
    clean
    assert Video.exists?(video.id)

    root_responds(entries: 1)
    clean
    assert Video.exists?(video.id)
  end

  test "checks plain HTTP libraries the same way" do
    http = Library.create!(name: "HTTP clean", path: "http://files.test/", kind: "http")
    kept = video(http, "kept.mp4")
    gone = video(http, "gone.mp4")
    down = video(http, "down.mp4")
    {"kept" => 200, "gone" => 404, "down" => 503}.each do |name, status|
      stub_request(:head, "http://files.test/#{name}.mp4").to_return(status: status)
    end

    stub_request(:get, "http://files.test/").to_return(body: "<html><body></body></html>")
    clean # empty index
    assert Video.exists?(gone.id)

    stub_request(:get, "http://files.test/").to_return(body: %(<a href="kept.mp4">kept.mp4</a>))
    clean
    assert Video.exists?(kept.id)
    assert Video.exists?(down.id)
    refute Video.exists?(gone.id)
  end

  test "keeps videos in a library kind it cannot check" do
    plex = Library.create!(name: "Plex", path: "http://plex.test", kind: "plex")
    video = video(plex, "clip.mp4")

    clean
    assert Video.exists?(video.id)
  end

  test "keeps imported videos that have no library yet" do
    video = video(nil, "clip.mp4")

    clean
    assert Video.exists?(video.id)
  end

  private

  def clean = CleanService.new.start

  def video(library, path) = media(Video, library, path)

  def media(type, library, path)
    type.new(library: library, path: path).tap do |item|
      item.checksums.build(checksum_type: :opensubtitles, hash_value: SecureRandom.hex(8))
      item.save!
    end
  end

  def root_responds(entries:)
    body = %(<D:multistatus xmlns:D="DAV:">#{"<D:response><D:href>/x</D:href></D:response>" * entries}</D:multistatus>)
    stub_request(:propfind, WEBDAV).with(headers: {"Depth" => "1"}).to_return(status: 207, body: body)
  end
end
