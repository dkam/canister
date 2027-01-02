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

  test "looks at more of a long video when that's quick" do
    @video.update_columns(duration: 7200)
    assert_equal 162, Faces::CastCheck.new(@video).moments.size

    # Any closer together, and two could share a keyframe
    @video.update_columns(duration: 1500)
    assert_equal 100, Faces::CastCheck.new(@video).moments.size

    @video.update_columns(duration: 7200, path: "film.mkv", library_id: remote_library.id)
    assert_equal 81, Faces::CastCheck.new(@video.reload).moments.size
  end

  test "looks at fewer frames of a long MP4 whose index can't be used" do
    @video.update_columns(duration: 7200, path: "film.mp4", library_id: remote_library.id)
    @video.reload
    assert_equal 162, Faces::CastCheck.new(@video).moments.size

    with_method(Faces::Mp4Index, :open, ->(*) {}) { check({}) }

    assert_equal 81, @video.cast_check_frames
  end

  test "half a video that can't be read isn't a lost connection" do
    @video.update_columns(duration: 7200)

    check({}, readable: ->(at) { at < 3600 })

    assert_equal 162, @video.cast_check_frames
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
        Faces::Namer.call(group.faces, person: Faces::Namer.person_from(name: "Annie"))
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
    people = (0..80).index_with { |i| [{0 => 1, 1 => 2}.fetch(i % 9, in_between)] }
    open_questions = []

    check(people, after_frames: -> { open_questions << @video.face_groups.count })

    assert_equal 2, open_questions.max
    assert_equal 1, open_questions.last
  end

  test "people combined while it runs stay combined, and keep being counted" do
    @video.update_columns(duration: 40)
    combined = false
    combine = -> {
      next if combined || @video.face_groups.count < 2
      FaceGroup.combine(FaceGroup.all.to_a)
      combined = true
    }

    check((0..39).index_with { |i| [1 + i % 2] }, after_frames: combine)

    assert_equal 40, @video.face_groups.sole.appearances
  end

  test "people combined while it runs aren't asked about again once they're skipped" do
    @video.update_columns(duration: 40)
    skip_both = -> { FaceGroup.combine(FaceGroup.all.to_a).destroy! if @video.face_groups.count == 2 }

    check((0..39).index_with { |i| [1 + i % 2] }, after_frames: skip_both)

    assert_equal 0, @video.face_groups.count
  end

  test "looking again keeps people combined, whether or not it finds them" do
    found = FaceGroup.combine([group_of(@video, 1), group_of(@video, 2)])
    missed = FaceGroup.combine([group_of(@video, 3), group_of(@video, 4)])

    check((0..9).index_with { |i| [1 + i % 2, 9] })

    assert_empty [found.id, missed.id] - @video.face_groups.ids
    assert_equal 3, @video.face_groups.count
    assert_equal [10, 4], [found, missed].map { |group| group.reload.appearances }
  end

  test "looking again keeps someone who was found in another video too" do
    group = group_of(@video, 1)
    Stranger.combine([group.stranger, group_of(Video.create!(path: "other.mp4"), 1).stranger])

    check({0 => [2], 1 => [2]})

    assert FaceGroup.exists?(group.id)
    assert_equal 2, @video.face_groups.count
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

  test "stops when the connection is lost partway, and keeps the people found by then" do
    @video.update_columns(duration: 81)

    assert_raises(Faces::FrameScan::FrameUnavailable) { check((0..80).index_with { [1] }, readable: 30) }

    assert_equal 30, @video.face_groups.sole.appearances
    assert_equal 30, @video.cast_check_frames
  end

  test "carries on past a few unreadable frames" do
    @video.update_columns(duration: 81)
    damaged = (40..60)

    check((0..80).index_with { [1] }, readable: ->(at) { !damaged.cover?(at) })

    assert_equal 61, @video.face_groups.sole.appearances
    assert_equal 81, @video.cast_check_frames
  end

  test "an unreadable video is an error, not an empty cast" do
    group = group_of(@video, 9)

    assert_raises(Faces::FrameScan::FrameUnavailable) { check({}, readable: false) }
    assert FaceGroup.exists?(group.id)
  end

  private

  def remote_library = Library.create!(name: "Films", kind: "http", path: "http://films.test/")

  # people: who is in the frame at each second, as an axis or [axis, wobble, towards]
  # readable: whether frames can be read, how many can be, or a test of their time
  def check(people, readable: true, after_frames: nil)
    unavailable = Faces::FrameScan::FrameUnavailable
    tries = Queue.new
    grab = ->(_input, at:, keyframe: false) {
      tries << at
      can_read = case readable
      when Integer then tries.size <= readable
      when Proc then readable.call(at)
      else readable
      end
      can_read ? "jpeg" : raise(unavailable)
    }
    helper = self
    faces_in = ->(_jpeg, at:) { people.fetch(at.floor, []).map { |look| helper.found_face(look, at: at) } }
    @video.define_singleton_method(:cast_check_reached) { |frames| super(frames).tap { after_frames&.call } }
    with_method(Faces::FrameScan, :grab, grab) do
      with_method(Faces::FrameScan, :faces_in, faces_in) { Faces::CastCheck.new(@video).call }
    end
  end
end
