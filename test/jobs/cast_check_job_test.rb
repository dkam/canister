require "test_helper"
require "support/face_test_helper"
require "turbo/broadcastable/test_helper"

class CastCheckJobTest < ActiveJob::TestCase
  include FaceTestHelper
  include Turbo::Broadcastable::TestHelper

  setup do
    @video = videos(:video)
    @video.update_columns(duration: 4)
  end

  test "a finished check is marked done" do
    @video.start_cast_check
    with_method(Faces::FrameScan, :grab, ->(_input, at:) { "jpeg" }) do
      with_method(Faces::FrameScan, :faces_in, ->(_jpeg, at:) { [] }) { perform_enqueued_jobs }
    end

    assert_predicate @video.reload, :cast_check_done?
  end

  test "an unreadable video is marked failed without failing the job" do
    unavailable = Faces::FrameScan::FrameUnavailable
    with_method(Faces::FrameScan, :grab, ->(_input, at:) { raise unavailable }) { CastCheckJob.perform_now(@video.id) }

    assert_predicate @video.reload, :cast_check_failed?
  end

  test "a check that stops partway says how far it got" do
    @video.update_columns(duration: 81)
    tries = Queue.new
    grab = ->(_input, at:) { (tries << at).size <= 12 ? "jpeg" : raise(Faces::FrameScan::FrameUnavailable) }

    streams = with_method(Faces::FrameScan, :grab, grab) do
      with_method(Faces::FrameScan, :faces_in, ->(_jpeg, at:) { [] }) do
        capture_turbo_stream_broadcasts(@video) { CastCheckJob.perform_now(@video.id) }
      end
    end

    assert_predicate @video.reload, :cast_check_failed?
    assert_match "Stopped after 12 of 81 frames", streams.last.to_s.squish
    assert_match "Look again", streams.last.to_s
  end

  test "progress shows on the video's page without touching the questions" do
    with_method(Faces::FrameScan, :grab, ->(_input, at:) { "jpeg" }) do
      with_method(Faces::FrameScan, :faces_in, ->(_jpeg, at:) { [] }) do
        streams = capture_turbo_stream_broadcasts(@video) { CastCheckJob.perform_now(@video.id) }

        assert_equal ["cast-check-status"], streams.map { |stream| stream["target"] }.uniq
        assert_includes streams.map { |stream| stream.to_s[/\d+ of \d+ frames/] }, "3 of 4 frames"
        assert_match "No one else to name", streams.last.to_s
      end
    end
  end

  test "a check isn't started twice while it's waiting its turn" do
    assert_enqueued_jobs(1) { 2.times { @video.start_cast_check } }

    travel 30.minutes
    assert_no_enqueued_jobs { @video.start_cast_check }
  end

  test "a slow check isn't mistaken for a dead one" do
    @video.start_cast_check
    4.times do |i|
      travel 4.minutes
      @video.cast_check_reached(i)
      assert_no_enqueued_jobs { @video.start_cast_check }
    end

    travel 6.minutes
    assert_enqueued_jobs(1) { @video.start_cast_check }
  end
end
