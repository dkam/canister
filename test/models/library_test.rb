require "test_helper"

class LibraryTest < ActiveSupport::TestCaseWithoutFixtures
  include ActiveJob::TestHelper

  # Non-transactional tests don't roll back; clean up persisted libraries so
  # path uniqueness doesn't leak between tests.
  teardown { Library.delete_all }

  test "validates name presence" do
    library = Library.new(path: "/videos", kind: "local")
    refute library.valid?
    assert library.errors[:name].any?
  end

  test "validates path presence" do
    library = Library.new(name: "Test", kind: "local")
    refute library.valid?
    assert library.errors[:path].any?
  end

  test "valid with name, path, and kind" do
    library = Library.new(name: "Test", path: "/videos", kind: "local")
    assert library.valid?
  end

  test "backend returns LocalBackend for local kind" do
    library = Library.new(name: "Test", path: "/videos", kind: "local")
    assert_instance_of Library::LocalBackend, library.backend
  end

  test "backend returns WebdavBackend for webdav kind" do
    library = Library.new(name: "Test", path: "http://example.com/", kind: "webdav")
    assert_instance_of Library::WebdavBackend, library.backend
  end

  test "backend returns UnsupportedBackend for unimplemented kind" do
    library = Library.new(name: "Test", path: "/videos", kind: "s3")
    assert_instance_of Library::UnsupportedBackend, library.backend
    refute library.backend_supported?
  end

  test "local? returns true for local kind" do
    library = Library.new(kind: "local")
    assert library.local?
  end

  test "local? returns false for webdav kind" do
    library = Library.new(kind: "webdav")
    refute library.local?
  end

  test "remote? is inverse of local?" do
    assert Library.new(kind: "webdav").remote?
    refute Library.new(kind: "local").remote?
  end

  test "destroying library destroys its videos" do
    library = Library.create!(name: "Test", path: "/videos", kind: "local")
    video = Video.new(path: "test/video.mp4", library: library)
    video.checksums.build(checksum_type: :opensubtitles, hash_value: "abc123")
    video.save!

    library.destroy!

    refute Video.exists?(video.id)
  end

  test "scan enqueues ScanJob with library id" do
    library = Library.create!(name: "Test", path: "/videos", kind: "local")

    assert_enqueued_with(job: ScanJob, args: [library.id]) do
      library.scan
    end
  end
end
