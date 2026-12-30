require "test_helper"

class Hls::TranscodeProcessTest < ActiveSupport::TestCase
  setup do
    @process = Hls::TranscodeProcess.new
    @stream = Hls::TranscodeProcess::TranscodeStream.new(start_segment: 460, highest_generated: 472,
      last_access: 1.minute.ago, last_requested_segment: 470)
    @process.instance_variable_set(:@stream, @stream)
  end

  test "follows the player through the segments it's making" do
    @process.touch(471)
    assert_equal 471, @process.last_requested_segment
    @process.touch(473) # the next one, which isn't ready
    assert_equal 473, @process.last_requested_segment
  end

  test "a stuck player asking for the start again doesn't move it" do
    @process.touch(0)
    assert_equal 470, @process.last_requested_segment
    assert_operator @process.idle_seconds, :<, 5
  end

  test "nor does a segment left over from another run" do
    @process.touch(900)
    assert_equal 470, @process.last_requested_segment
  end
end
