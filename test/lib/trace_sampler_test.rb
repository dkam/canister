require "test_helper"

class TraceSamplerTest < ActiveSupport::TestCaseWithoutFixtures
  test "times every page, a few of the pictures, and no streams or polling" do
    {
      1.0 => %w[/ /s/abc /media /videos/abc /videos /jobs /libraries/abc /mcp /jellyfin/Items /jellyfin/Items/abc/PlaybackInfo],
      0.05 => %w[/search /s/abc/picture.jpg /s/abc/preview.mp4 /s/abc/play /images/abc/thumbnail /images/abc/file /videos/abc/screenshot /videos/abc/preview /videos/abc/vtt/sprite
        /videos/abc/watch /galleries/abc/3 /jellyfin/Items/abc/Images/Primary /jellyfin/Sessions/Playing/Progress
        /rails/active_storage/blobs/redirect/abc/a.jpg],
      0.0 => %w[/up /s/abc/video.mp4 /s/abc/download /cable /jobs/status /settings/activity /videos/abc/stream /videos/abc/stream_mp4 /videos/abc/stream_hls
        /videos/abc/stream_hls/12 /jellyfin/Videos/abc/stream /jellyfin/videos/abc/stream.mkv /jellyfin/Videos/abc/converted.mp4 /jellyfin/System/Ping]
    }.each do |rate, paths|
      paths.each { |path| assert_equal rate, sample("http.server", path), path }
    end
  end

  test "times jobs that run once, and a few of those a scan queues for every file" do
    {"ScanJob" => 1.0, "TranscodeJob" => 1.0, "GenerateThumbnailJob" => 0.05, "Turbo::Streams::BroadcastStreamJob" => 0.05}.each do |job, rate|
      assert_equal rate, sample("queue.process", job), job
    end
    assert_equal 0.0, sample("websocket.server", "Turbo::StreamsChannel#subscribed")
  end

  test "knows only jobs that exist" do
    TraceSampler::FLOOD_JOBS.each { |name| assert name.safe_constantize, name }
  end

  test "the share scales everything" do
    assert_equal 0.5, sample("http.server", "/media", share: 0.5)
    assert_in_delta 0.025, sample("http.server", "/images/abc/thumbnail", share: 0.5)
  end

  private

  def sample(op, name, share: 1.0)
    TraceSampler.rate({transaction_context: {op: op, name: name}}, share: share)
  end
end
