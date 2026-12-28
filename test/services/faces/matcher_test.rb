require "test_helper"
require "support/face_test_helper"

class Faces::MatcherTest < ActiveSupport::TestCase
  include FaceTestHelper

  test "suggests the people a face looks like, best first" do
    annie = person_named("Annie")
    lookalike = person_named("Lookalike")
    stranger = person_named("Stranger")
    named_face(annie, 1)
    named_face(lookalike, 2)
    named_face(stranger, 3)

    matches = Faces::Matcher.call(embedding(1, wobble: 0.5, towards: 2))

    assert_equal [annie, lookalike], matches.map(&:person)
    assert_predicate matches.first, :strong?
    refute_predicate matches.last, :strong?
  end

  test "goes by a person's closest face" do
    annie = person_named("Annie")
    named_face(annie, 1)
    named_face(annie, 5)

    assert_in_delta 1.0, Faces::Matcher.call(embedding(5)).sole.similarity, 0.001
  end

  test "ignores faces nobody has named" do
    Face.create_from!(found_face(1), video: videos(:video))

    assert_empty Faces::Matcher.call(embedding(1))
  end
end
