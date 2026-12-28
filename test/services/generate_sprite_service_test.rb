require "test_helper"

class GenerateSpriteServiceTest < ActiveSupport::TestCase
  test "initializes with video" do
    video = videos(:video)
    service = GenerateSpriteService.new(video: video)
    assert_instance_of GenerateSpriteService, service
  end

  test "start is a no-op for a video with no duration" do
    video = videos(:video)
    video.update_column(:duration, 0)
    service = GenerateSpriteService.new(video: video)
    assert_nil service.start
  end
end
