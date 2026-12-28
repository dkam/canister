require "test_helper"
require "support/face_test_helper"

class Faces::FrameSourceTest < ActiveSupport::TestCaseWithoutFixtures
  include FaceTestHelper

  Index = Struct.new(:frames, :closed) do
    def read(moment) = frames[moment]
    def close = self.closed = true
  end

  setup do
    @video = Video.new(path: "film.mp4", library: Library.new(name: "Films", kind: "http", path: "http://films.test/"))
    @grabs = []
  end

  test "frames far apart come from the index, or exactly when it has none" do
    index = Index.new({10 => [8.2, "keyframe"]})

    assert_equal [[8.2, "keyframe"], [40, "frame"]], read([10, 40], index: index)
    assert_equal [[40, false]], @grabs
    assert index.closed
  end

  test "frames far apart are keyframes without an index too" do
    read([10, 40], index: nil)

    assert_equal [[10, true], [40, true]], @grabs
  end

  test "frames close together are exact" do
    read([1, 2, 3], index: -> { raise "not needed" })

    assert_equal [false], @grabs.map(&:last).uniq
  end

  test "an unreadable frame is nil" do
    with_method(Faces::FrameScan, :grab, ->(*, **) { raise Faces::FrameScan::FrameUnavailable }) do
      assert_nil Faces::FrameSource.open(@video, [1, 2]) { |source| source.read(1) }
    end
  end

  private

  def read(moments, index:)
    grabs = @grabs
    grab = ->(_input, at:, keyframe: false) { grabs << [at, keyframe]; "frame" }
    with_method(Faces::FrameScan, :grab, grab) do
      with_method(Faces::Mp4Index, :open, ->(*) { index.respond_to?(:call) ? index.call : index }) do
        Faces::FrameSource.open(@video, moments) { |source| moments.map { |at| source.read(at) } }
      end
    end
  end
end
