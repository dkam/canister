require "test_helper"

class ZipUtilityTest < ActiveSupport::TestCase
  FakeGallery = Struct.new(:checksum, :path, :files)

  setup do
    @dir = Dir.mktmpdir
    @checksum = "zip-utility-test-#{SecureRandom.hex(4)}"
    zip_path = File.join(@dir, "gallery.zip")
    Zip::File.open(zip_path, create: true) do |zip|
      zip.get_output_stream("photo.jpg") { |f| f.write("image bytes") }
    end
    @gallery = FakeGallery.new(@checksum, zip_path, ZipUtility.get_files(zip_path))
  end

  teardown do
    FileUtils.rm_rf(@dir)
    FileUtils.rm_rf(File.join(Canister::STASH_CACHE_DIRECTORY, @checksum))
  end

  test "get_image extracts the file into the gallery's cache directory" do
    path = ZipUtility.get_image(gallery: @gallery, index: 0)

    assert_equal File.join(Canister::STASH_CACHE_DIRECTORY, @checksum, "photo.jpg"), path
    assert_equal "image bytes", File.read(path)
  end
end
