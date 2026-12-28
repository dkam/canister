require "test_helper"
require "open3"

class VideoEncoderTest < ActiveSupport::TestCaseWithoutFixtures
  # Runs the real filter, since what matters is how ffmpeg evaluates it
  def scaled_size(size)
    filter = VideoEncoder.video_opts(copy: false).then { |args| args[args.index("-vf") + 1] }
    png, _status = Open3.capture2("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "color=s=#{size}",
      "-vf", filter, "-frames:v", "1", "-c:v", "png", "-f", "image2pipe", "-", binmode: true)
    png[16, 8].unpack("NN").join("x")
  end

  test "caps landscape and portrait video alike, and never upscales" do
    assert_equal "1920x1080", scaled_size("3840x2160")
    assert_equal "1080x1920", scaled_size("2160x3840")
    assert_equal "1080x1920", scaled_size("1080x1920")
    assert_equal "640x360", scaled_size("640x360")
  end
end
