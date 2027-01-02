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

  test "an exported video comes back with its markers" do
    video = videos(:video)
    video.checksums.create!(checksum_type: :opensubtitles, hash_value: "cd" * 8)
    marker = video_markers(:marker)
    marker.update!(title: nil, end_seconds: 7.5, rating: 80, tags: [tags(:tag_1)], people: [people(:person)])
    video.choose_kind("music_video")

    ExportService.new.start
    [MediaItem, Tag, Person, Studio].each(&:destroy_all)
    ImportService.new.start

    copy = Video.find(video.id)
    assert_equal ["music_video", true], [copy.kind, copy.kind_chosen?]
    copy = VideoMarker.find(marker.id)
    assert_equal [nil, 5, 7.5, 80, ["Tag 1"], ["Person"]],
      [copy.title, copy.seconds, copy.end_seconds, copy.rating, copy.tag_list, copy.people.map(&:name)]
  end

  test "people who share a name come back as themselves, with their aliases and what they did" do
    video = videos(:video)
    video.checksums.create!(checksum_type: :opensubtitles, hash_value: "cd" * 8)
    annie, namesake = 2.times.map { Person.create!(name: "Annie") }
    annie.update!(note: "Norwegian singer", alias_names: "Anne, Strand\nAnne S")
    Contribution.set_kinds(%w[director musician], person: annie, video: video)
    video_markers(:marker).update!(people: [namesake])

    ExportService.new.start
    [MediaItem, Tag, Person, Studio].each(&:destroy_all)
    ImportService.new.start

    copy = Person.find(annie.id)
    assert_equal ["Norwegian singer", ["Anne S", "Anne, Strand"]], [copy.note, copy.aliases.map(&:name)]
    assert_equal [[annie.id, "director"], [annie.id, "musician"]], Video.find(video.id).contributions.pluck(:person_id, :kind).sort
    assert_equal [namesake.id], VideoMarker.find(video_markers(:marker).id).person_ids
  end

  test "a band comes back with its members" do
    band = Person.create!(name: "Massive Attack", kind: :group, members: [people(:person)])

    ExportService.new.start
    [MediaItem, Tag, Person, Studio].each(&:destroy_all)
    ImportService.new.start

    copy = Person.find(band.id)
    assert_predicate copy, :kind_group?
    assert_equal ["Person"], copy.members.map(&:name)
  end

  private

  def redefine(name, value)
    Canister.send(:remove_const, name)
    Canister.const_set(name, value)
  end
end
