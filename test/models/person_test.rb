require "test_helper"
require "support/face_test_helper"

class PersonTest < ActiveSupport::TestCase
  include FaceTestHelper

  setup { @annie = person_named("Annie") }

  test "is found by any name or the note, whoever is called exactly that first" do
    @annie.update!(note: "Norwegian singer", alias_names: "Anne Lilia Berge Strand")
    hall = person_named("Annie Hall")
    anne = person_named("Anne")
    anne.update!(alias_names: "Annie")

    assert_equal [@annie, anne, hall], Person.matching("annie").to_a
    assert_equal [@annie], Person.matching("strand anne").to_a
    assert_equal [@annie], Person.matching("annie norwegian").to_a
    assert_empty Person.matching("100%").to_a
    assert_equal [@annie], Person.search_for("strand").to_a
    assert_equal [@annie, anne].to_set, Person.called(" ANNIE ").to_set
  end

  test "editing the other names keeps, adds and removes them" do
    @annie.update!(alias_names: "Anne\nAnnie S")
    kept = @annie.aliases.find_by(name: "Anne")
    @annie.reload.update!(alias_names: " Anne \r\n\r\nannie\nAnne  Strand\nanne strand")

    assert_equal ["Anne", "Anne Strand"], @annie.reload.aliases.map(&:name)
    assert_equal kept, @annie.aliases.first
  end

  test "someone who did two things in a video is in it once" do
    video = videos(:video)
    video.people << @annie
    Contribution.set_kinds(%w[director musician nonsense], person: @annie, video: video)

    assert_equal [@annie], video.reload.people.to_a
    assert_equal [video], @annie.videos.to_a
    assert_equal %w[director musician], video.contributions.map(&:kind).sort
    video.update!(person_ids: [@annie.id, people(:person).id])
    assert_equal ["director", "musician", nil].to_set, video.reload.contributions.map(&:kind).to_set
    video.update!(person_ids: [])
    assert_empty video.reload.contributions
  end
end
