require "test_helper"
require "support/face_test_helper"

class Faces::CastCheckTest < ActiveSupport::TestCase
  include FaceTestHelper

  setup do
    @video = videos(:video)
    @video.update_columns(duration: 10)
  end

  test "looks at the middle of evenly spaced slices" do
    assert_equal [0.5, 1.5, 2.5], Faces::CastCheck.new(@video).moments.first(3)

    @video.update_columns(duration: 810)
    moments = Faces::CastCheck.new(@video).moments
    assert_equal 81, moments.size
    assert_equal [5.0, 805.0], [moments.first, moments.last]
  end

  test "saves a group for each person who keeps appearing" do
    check({0 => [1, 2], 1 => [1], 2 => [1, 2], 3 => [7]})

    assert_equal [3, 2], @video.face_groups.most_seen_first.pluck(:appearances)
    assert_equal 0, Face.named.count
    assert @video.faces.all? { |face| face.crop.attached? }
  end

  test "a longer video needs a third sighting" do
    @video.update_columns(duration: 40)

    check({0 => [1, 2], 1 => [1, 2], 2 => [1]})

    assert_equal [3], @video.face_groups.pluck(:appearances)
  end

  test "doesn't ask about someone already named in this video" do
    annie = person_named("Annie")
    named_face(annie, 1)
    @video.people << annie

    check({0 => [1, 2], 1 => [1, 2]})

    assert_equal 1, @video.face_groups.count
    assert_in_delta 1.0, Faces::Similarity.between(@video.face_groups.sole.embedding, embedding(2)), 0.001
  end

  test "asks about someone known only from another video" do
    named_face(person_named("Annie"), 1)

    check({0 => [1], 1 => [1]})

    assert_equal 1, @video.face_groups.count
  end

  test "looking again replaces the old questions and keeps named faces" do
    old = group_of(@video, 9)
    kept = named_face(person_named("Annie"), 1)

    check({0 => [2], 1 => [2]})

    refute FaceGroup.exists?(old.id)
    assert Face.exists?(kept.id)
    assert_equal 1, @video.face_groups.count
  end

  test "an unreadable video is an error, not an empty cast" do
    group = group_of(@video, 9)

    assert_raises(Faces::FrameScan::FrameUnavailable) { check({}, readable: false) }
    assert FaceGroup.exists?(group.id)
  end

  private

  # people: which people (axes) are in the frame at each second
  def check(people, readable: true)
    unavailable = Faces::FrameScan::FrameUnavailable
    grab = ->(_input, at:) { readable ? "jpeg" : raise(unavailable) }
    helper = self
    faces_in = ->(_jpeg, at:) { people.fetch(at.floor, []).map { |axis| helper.found_face(axis, at: at) } }
    with_method(Faces::FrameScan, :grab, grab) do
      with_method(Faces::FrameScan, :faces_in, faces_in) { Faces::CastCheck.new(@video).call }
    end
  end
end
