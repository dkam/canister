require "test_helper"
require "support/face_test_helper"

class Faces::NamerTest < ActiveSupport::TestCase
  include FaceTestHelper

  setup { @video = videos(:video) }

  test "a typed name finds the person who has it, whatever its case" do
    annie = person_named("Annie")

    assert_equal annie, Faces::Namer.person_from(name: " annie ")
    assert_equal annie, Faces::Namer.person_from(person_id: annie.id)
    assert_nil Faces::Namer.person_from(name: " ")
  end

  test "an alias finds its person, but a name that several have doesn't choose between them" do
    annie = person_named("Annie")
    annie.update!(alias_names: "Anne Strand")
    assert_equal annie, Faces::Namer.person_from(name: "anne strand")

    namesake = Faces::Namer.person_from(new_name: "Annie")
    refute_equal annie, namesake
    error = assert_raises(Faces::Namer::Ambiguous) { Faces::Namer.person_from(name: "annie") }
    assert_equal [annie, namesake], error.people
  end

  test "a new name makes a new person" do
    assert_difference("Person.count") { assert_equal "Robyn", Faces::Namer.person_from(name: "Robyn").name }
  end

  test "naming a group links the person to the video and gives them a picture" do
    group = group_of(@video, 1)
    annie = person_named("Annie")

    Faces::Namer.call(group.faces, person: annie, video: @video)

    assert_equal [annie], @video.reload.people
    assert_equal 2, annie.faces.count
    assert annie.reload.image.attached?
    refute FaceGroup.exists?(group.id)
  end

  test "naming someone twice links them once and keeps their picture" do
    annie = person_named("Annie")
    2.times { |i| Faces::Namer.call(group_of(@video, i + 1).faces, person: annie, video: @video) }

    assert_equal [annie], @video.reload.people
    assert_equal 1, ActiveStorage::Attachment.where(record_type: "Person", record_id: annie.id).count
  end

  test "stops asking about other groups of the same person, and only those" do
    first = group_of(@video, 1)
    same = group_of(@video, 1)
    other = group_of(@video, 2)

    Faces::Namer.call(first.faces, person: person_named("Annie"), video: @video)

    refute FaceGroup.exists?(same.id)
    assert FaceGroup.exists?(other.id)
  end
end
