require "test_helper"
require "support/face_test_helper"

class PersonMergerTest < ActiveSupport::TestCase
  include FaceTestHelper

  setup do
    @video = videos(:video)
    @annie = person_named("Annie")
    @other = person_named("Anne Lilia Berge Strand")
  end

  test "keeps the other's names as aliases, and what the person kept didn't have" do
    @other.update!(note: "Norwegian singer", alias_names: "Anne S\nannie", country: "Norway", favorite: true)
    @annie.update_columns(country: "NO")

    PersonMerger.call(from: @other, into: @annie)

    refute Person.exists?(@other.id)
    assert_equal ["Anne Lilia Berge Strand", "Anne S"], @annie.reload.aliases.map(&:name)
    assert_equal ["Annie", "Norwegian singer", "NO", true], [@annie.name, @annie.note, @annie.country, @annie.favorite]
    assert_equal [@annie], Person.matching("berge strand").to_a
  end

  test "moves faces, with their pictures, and markers" do
    face = named_face(@other, 1)
    marker = video_markers(:marker)
    marker.update!(people: [@annie, @other])
    @other.picture_from(face)

    PersonMerger.call(from: Person.find(@other.id), into: @annie)

    assert_equal [face], @annie.reload.faces.to_a
    assert face.reload.crop.attached?
    assert_equal [@annie], marker.reload.people.to_a
    assert_equal face.crop.download, @annie.image.download
  end

  test "joins what both did in the same video" do
    Contribution.set_kinds(%w[actor director], person: @other, video: @video)
    Contribution.set_kinds(%w[actor musician], person: @annie, video: @video)
    second = Video.create!(path: "second.mp4")
    Contribution.set_kinds([], person: @other, video: second)
    Contribution.set_kinds(%w[actor], person: @annie, video: second)

    PersonMerger.call(from: @other, into: @annie)

    assert_equal %w[actor director musician], @annie.contributions.where(video: @video).map(&:kind).sort
    assert_equal ["actor"], @annie.contributions.where(video: second).map(&:kind)
    assert_equal [@annie], @video.reload.people.to_a
  end

  test "works when both are only in the video, and when the person kept has no name" do
    [@annie, @other].each { |person| person.contributions.create!(video: @video) }
    @annie.update_columns(name: nil)

    PersonMerger.call(from: @other, into: @annie)

    assert_equal ["Anne Lilia Berge Strand", []], [@annie.name, @annie.aliases.to_a]
    assert_equal [nil], @annie.contributions.map(&:kind)
  end

  test "keeps bands, without making anyone a member of themselves" do
    band = Person.create!(name: "Band", kind: :group, members: [@annie, @other])
    @annie.groups << @other

    PersonMerger.call(from: @other, into: @annie)

    assert_equal [@annie], band.reload.members.to_a
    assert_equal [band], @annie.reload.groups.to_a
  end

  test "someone merged with a band becomes one" do
    @other.update!(kind: :group, members: [people(:person)])

    PersonMerger.call(from: @other, into: @annie)

    assert_predicate @annie.reload, :kind_group?
    assert_equal [people(:person)], @annie.members.to_a
  end

  test "nobody can be merged into themselves" do
    assert_raises(ArgumentError) { PersonMerger.call(from: @annie, into: Person.find(@annie.id)) }
    assert Person.exists?(@annie.id)
  end
end
