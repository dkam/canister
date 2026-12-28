require "test_helper"
require "support/face_test_helper"

class Faces::GrouperTest < ActiveSupport::TestCase
  include FaceTestHelper

  test "puts lookalike faces together, biggest group first" do
    faces = [found_face(1, at: 1), found_face(2, at: 2), found_face(2, at: 3, wobble: 0.3), found_face(1, at: 4), found_face(2, at: 5)]

    groups = Faces::Grouper.call(faces)

    assert_equal [[2, 3, 5], [1, 4]], groups.map { |group| group.map { |f| f.at_ms / 1000 }.sort }
  end

  test "never puts two faces from one frame together" do
    groups = Faces::Grouper.call([found_face(1, at: 1), found_face(1, at: 1)])

    assert_equal [1, 1], groups.map(&:size)
  end

  test "copes with no faces" do
    assert_equal [], Faces::Grouper.call([])
  end
end
