require "test_helper"

class Library::UnsupportedBackendTest < ActiveSupport::TestCaseWithoutFixtures
  test "library wires unimplemented kinds to UnsupportedBackend instead of raising" do
    %w[s3 jellyfin plex dlna].each do |kind|
      library = Library.new(name: kind, path: "#{kind}://example", kind: kind)
      assert_instance_of Library::UnsupportedBackend, library.backend, "#{kind} should use UnsupportedBackend"
    end
  end

  test "reports itself as unsupported and unavailable" do
    backend = Library::UnsupportedBackend.new(Library.new(name: "S3", path: "s3://bucket", kind: "s3"))

    refute backend.supported?
    refute backend.available?
    assert_equal :unsupported, backend.status
    assert_equal "Unsupported backend", backend.status_label
  end

  test "all operations are safe no-ops" do
    backend = Library::UnsupportedBackend.new(Library.new(name: "S3", path: "s3://bucket", kind: "s3"))

    assert_equal [], backend.list_files(extensions: %w[mp4])
    refute backend.file_exists?("a.mp4")
    assert_nil backend.ffmpeg_input("a.mp4")
    assert_nil backend.file_size("a.mp4")
    assert_nil backend.read_range("a.mp4", 0..10)
    assert_nil backend.absolute_path("a.mp4")
  end

  test "supported backends report their status" do
    library = Library.new(name: "Local", path: "/videos", kind: "local")
    assert library.backend.supported?
    assert_equal :available, library.backend.status
    assert_equal "Available", library.backend.status_label
  end
end
