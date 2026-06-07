require "test_helper"

class Library::HttpBackendTest < ActiveSupport::TestCaseWithoutFixtures
  ROOT = "http://sleeper-service.local:8081/Video/MusicVideos/".freeze

  # Typical `rclone serve http` / nginx autoindex listing.
  INDEX_HTML = <<~HTML
    <!DOCTYPE html>
    <html><head><title>/Video/MusicVideos/</title></head><body>
    <h1>/Video/MusicVideos/</h1>
    <a href="../">Parent Directory</a><br/>
    <a href="?sort=name">Name</a><br/>
    <a href="Aphex%20Twin/">Aphex Twin/</a><br/>
    <a href="freq%20nasty%20-%20boomin.mp4">freq nasty - boomin.mp4</a><br/>
    <a href="cover.jpg">cover.jpg</a><br/>
    </body></html>
  HTML

  setup do
    @library = Library.new(name: "Sleeper", path: ROOT, kind: "http")
    @backend = @library.backend
    @root = URI.parse(ROOT)
  end

  test "library wires http kind to HttpBackend" do
    assert_instance_of Library::HttpBackend, @backend
  end

  test "is an HTTP-based backend sharing WebDAV file access" do
    assert_kind_of Library::HttpBackend, Library::WebdavBackend.new(@library)
    assert_equal [Library::WebdavBackend, Library::HttpBackend, Library::Backend],
      Library::WebdavBackend.ancestors.first(3)
  end

  test "entries collects matching files and subdirectories" do
    dirs, files = @backend.send(:entries, INDEX_HTML, @root, @root, %w[mp4 mkv])

    assert_equal ["freq nasty - boomin.mp4"], files
    assert_equal ["#{ROOT}Aphex%20Twin/"], dirs.map(&:to_s)
  end

  test "entries skips parent and sort links" do
    dirs, _files = @backend.send(:entries, INDEX_HTML, @root, @root, %w[mp4])

    refute(dirs.any? { |d| d.to_s.include?("..") || d.to_s.include?("?") })
  end

  test "entries excludes non-matching extensions" do
    _dirs, files = @backend.send(:entries, INDEX_HTML, @root, @root, %w[mp4 mkv])

    refute(files.any? { |f| f.end_with?(".jpg") })
  end

  test "entries decodes URL-encoded file names" do
    _dirs, files = @backend.send(:entries, INDEX_HTML, @root, @root, %w[mp4])

    assert_includes files, "freq nasty - boomin.mp4"
  end

  test "entries keeps nested paths relative to the library root" do
    sub = URI.parse("#{ROOT}Aphex%20Twin/")
    html = %(<a href="Windowlicker.mp4">Windowlicker.mp4</a>)

    _dirs, files = @backend.send(:entries, html, sub, @root, %w[mp4])

    assert_equal ["Aphex Twin/Windowlicker.mp4"], files
  end

  test "entries ignores links outside the library root" do
    html = %(<a href="http://elsewhere.local/other.mp4">other</a><a href="/etc/passwd.mp4">esc</a>)

    _dirs, files = @backend.send(:entries, html, @root, @root, %w[mp4])

    assert_empty files
  end

  test "ffmpeg_input builds an encoded URL for a discovered file" do
    url = @backend.ffmpeg_input("Aphex Twin/Windowlicker.mp4")

    assert_equal "#{ROOT}Aphex%20Twin/Windowlicker.mp4", url
  end
end
