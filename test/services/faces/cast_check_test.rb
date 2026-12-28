require "test_helper"
require "support/face_test_helper"
require "turbo/broadcastable/test_helper"

class Faces::CastCheckTest < ActiveSupport::TestCase
  include FaceTestHelper
  include Turbo::Broadcastable::TestHelper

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

  test "asks about people as they're found, and keeps the question open as more is seen" do
    @video.update_columns(duration: 40)
    asked = []
    streams = capture_turbo_stream_broadcasts(@video) do
      check((0..39).index_with { [1] }, after_frames: -> { asked << @video.face_groups.pluck(:id, :appearances) })
    end

    assert_operator asked.reject(&:empty?).first.first.last, :<, 40
    assert_equal 1, asked.flatten(1).map(&:first).uniq.size
    assert_equal 40, @video.face_groups.sole.appearances
    assert_equal Faces::CastCheck::FACES_KEPT, @video.face_groups.sole.faces.count
    assert_equal 1, streams.count { |stream| stream["action"] == "append" }
  end

  test "someone skipped or named while it runs isn't asked about again" do
    @video.update_columns(duration: 40)
    answer = -> {
      @video.face_groups.each do |group|
        next group.destroy! if Faces::Similarity.between(group.embedding, embedding(2)) > 0.9
        Faces::Namer.call(group.faces, person: Faces::Namer.person_from(name: "Annie"), video: Video.find(@video.id))
      end
    }

    check((0..39).index_with { [1, 2] }, after_frames: answer)

    assert_equal 0, @video.face_groups.count
    assert_equal ["Annie"], @video.reload.people.map(&:name)
  end

  test "two questions that turn out to be one person become one" do
    @video.update_columns(duration: 81)
    # The first two passes see two looks with nothing in common. The rest see one
    # in between, which joins them.
    in_between = [1, 1.0, 2]
    people = (0..80).index_with { |i| [{0 => 1, 1 => 2}.fetch(i % Faces::CastCheck::PASSES, in_between)] }
    open_questions = []

    check(people, after_frames: -> { open_questions << @video.face_groups.count })

    assert_equal 2, open_questions.max
    assert_equal 1, open_questions.last
  end

  test "gives up early when nothing can be read" do
    @video.update_columns(duration: 810)
    tries = Queue.new
    grab = ->(_input, at:) { tries << at; raise Faces::FrameScan::FrameUnavailable }

    with_method(Faces::FrameScan, :grab, grab) do
      assert_raises(Faces::FrameScan::FrameUnavailable) { Faces::CastCheck.new(@video).call }
    end
    assert_equal Faces::CastCheck::GIVE_UP_AFTER, tries.size
  end

  test "an unreadable video is an error, not an empty cast" do
    group = group_of(@video, 9)

    assert_raises(Faces::FrameScan::FrameUnavailable) { check({}, readable: false) }
    assert FaceGroup.exists?(group.id)
  end

  private

  # people: who is in the frame at each second, as an axis or [axis, wobble, towards]
  def check(people, readable: true, after_frames: nil)
    unavailable = Faces::FrameScan::FrameUnavailable
    grab = ->(_input, at:) { readable ? "jpeg" : raise(unavailable) }
    helper = self
    faces_in = ->(_jpeg, at:) { people.fetch(at.floor, []).map { |look| helper.found_face(look, at: at) } }
    @video.define_singleton_method(:cast_check_reached) { |frames| super(frames).tap { after_frames&.call } }
    with_method(Faces::FrameScan, :grab, grab) do
      with_method(Faces::FrameScan, :faces_in, faces_in) { Faces::CastCheck.new(@video).call }
    end
  end
end
