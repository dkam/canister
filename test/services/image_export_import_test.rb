require "test_helper"

class ImageExportImportTest < ActiveSupport::TestCase
  setup do
    @dir = Dir.mktmpdir("metadata")
    @originals = Canister.constants.grep(/\ASTASH_(METADATA|VIDEOS|IMAGES|GALLERIES|PEOPLE|STUDIOS)_DIRECTORY\z|\ASTASH_MAPPINGS_FILE\z/)
      .index_with { |name| Canister.const_get(name) }
    metadata = Canister::STASH_METADATA_DIRECTORY
    @originals.each { |name, path| redefine(name, path.sub(metadata, @dir)) }
  end

  teardown do
    @originals.each { |name, path| redefine(name, path) }
    FileUtils.rm_rf(@dir)
  end

  test "an exported image comes back with its tags and rating" do
    image = Image.new(path: "cat.gif", title: "Cat", rating: 80, width: 20, height: 10, animated: true)
    image.checksums.build(checksum_type: :opensubtitles, hash_value: "ab" * 8)
    image.save!
    image.add_tag("cats")

    ExportService.new.start
    # An import starts from an empty database
    [MediaItem, Tag, Person, Studio].each(&:destroy_all)
    ImportService.new.start

    copy = Image.find(image.id)
    assert_equal ["cat.gif", "Cat", 80, 20, true], [copy.path, copy.title, copy.rating, copy.width, copy.animated]
    assert_equal [["cats"], "ab" * 8], [copy.tag_list, copy.checksum]
  end

  private

  def redefine(name, value)
    Canister.send(:remove_const, name)
    Canister.const_set(name, value)
  end
end
