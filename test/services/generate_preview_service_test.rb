require "test_helper"

class GeneratePreviewServiceTest < ActiveSupport::TestCase
  test "initializes with video" do
    video = videos(:video)
    service = GeneratePreviewService.new(video: video)
    assert_instance_of GeneratePreviewService, service
  end

  test "attaches a preview clip" do
    Dir.mktmpdir do |dir|
      clip = File.join(dir, "clip.mp4")
      assert system("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=64x36:rate=25:duration=2", "-pix_fmt", "yuv420p", clip)
      video = videos(:video)
      video.define_singleton_method(:ffmpeg_input) { clip }

      GeneratePreviewService.new(video: video).start

      assert_predicate video.preview_clip, :attached?
      assert_operator video.preview_clip.byte_size, :>, 0
    end
  end
end
