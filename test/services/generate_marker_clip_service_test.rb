require "test_helper"

class GenerateMarkerClipServiceTest < ActiveSupport::TestCase
  setup do
    @dir = Dir.mktmpdir
    clip = File.join(@dir, "it's a film.mp4")
    assert system("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=64x36:rate=25:duration=30", "-g", "25", "-pix_fmt", "yuv420p", clip)
    @marker = video_markers(:marker)
    @marker.video.duration = 30
    @marker.video.define_singleton_method(:ffmpeg_input) { clip }
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "shows ten seconds from a spot" do
    assert_in_delta 10, clip_length, 0.2
  end

  test "shows a stretch from start to end, up to a limit" do
    @marker.end_seconds = 7.5
    @marker.save!
    assert_in_delta 2.5, clip_length, 0.2

    @marker.update!(end_seconds: 29)
    assert_in_delta 20, clip_length, 0.2
  end

  test "shows the last second for a marker at the very end" do
    @marker.update!(seconds: 30)
    assert_in_delta 1, clip_length, 0.2
  end

  test "leaves the clip to the next job if the marker moved meanwhile" do
    service = GenerateMarkerClipService.new(marker: @marker)
    VideoMarker.where(id: @marker.id).update_all(seconds: 12)
    service.start
    refute_predicate @marker.clip, :attached?
  end

  test "says why it failed" do
    @marker.video.define_singleton_method(:ffmpeg_input) { "/nowhere.mp4" }
    error = assert_raises(VideoCutter::Error) { GenerateMarkerClipService.new(marker: @marker).start }
    assert_match(/No such file/, error.message)
  end

  private

  def clip_length
    video = @marker.video
    @marker.association(:video).target = video
    GenerateMarkerClipService.new(marker: @marker).start
    @marker.clip.open { |file| FFMPEG::Movie.new(file.path).duration }.tap { @marker.association(:video).target = video }
  end
end
