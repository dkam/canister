require "test_helper"
require "support/face_test_helper"

class CastCheckJobTest < ActiveJob::TestCase
  include FaceTestHelper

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

  test "a check already running isn't started twice, until it's clearly dead" do
    assert_enqueued_jobs(1) { 2.times { @video.start_cast_check } }

    travel 20.minutes
    assert_enqueued_jobs(1) { @video.start_cast_check }
  end
end
