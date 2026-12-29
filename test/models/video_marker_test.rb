require "test_helper"

class VideoMarkerTest < ActiveSupport::TestCase
  setup { @marker = video_markers(:marker) }

  test "needs only a time" do
    assert VideoMarker.new(video: videos(:video), seconds: 0).valid?
    refute VideoMarker.new(video: videos(:video)).valid?
    refute VideoMarker.new(video: videos(:video), seconds: -1).valid?
  end

  test "the end comes after the start" do
    refute @marker.update(end_seconds: 5)
    assert @marker.update(end_seconds: 5.5)
  end

  test "is named after its people and tags when it has no title" do
    assert_equal "Marker", @marker.label

    @marker.update!(title: "", tags: [tags(:tag_1)], people: [people(:person)])
    assert_equal "Person, Tag 1", @marker.label

    @marker.update!(title: "The chase")
    assert_equal "The chase", @marker.label
  end

  test "reads and writes times without moving them" do
    {"0:05" => 5, "0:10.7" => 10.7, "10:00" => 600, "1:02:03.25" => 3723.25, "2:00:00" => 7200}.each do |text, seconds|
      @marker.start_time = text
      assert_equal seconds.to_d, @marker.seconds, text
      assert_equal text, @marker.start_time
    end

    @marker.start_time = "90"
    assert_equal "1:30", @marker.start_time
  end

  test "refuses a time it can't read" do
    refute @marker.update(start_time: "soon")
    refute @marker.reload.update(start_time: "")
    refute @marker.reload.update(end_time: "later")
    assert @marker.reload.update(end_time: "")
  end
end
