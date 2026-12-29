require "test_helper"

# An old AVI, which no browser plays, converted while it's watched
class ConvertedStreamsTest < ActionDispatch::IntegrationTest
  setup do
    @dir = Dir.mktmpdir("converted", Rails.root.join("tmp"))
    # Keyframes ten seconds apart, so that seeking to 24 seconds lands between two
    assert system("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=160x90:rate=25:duration=30",
      "-f", "lavfi", "-i", "sine=duration=30", "-c:v", "mpeg4", "-g", "250", "-c:a", "libmp3lame", "#{@dir}/old.avi")
    library = Library.create!(name: "Old", kind: "local", path: Pathname.new(@dir).relative_path_from(Rails.root).to_s)
    @video = Video.create!(title: "Old", path: "old.avi", library: library)
    @video.probe!
  end

  teardown do
    Hls::StreamManager.instance.send(:instance_variable_get, :@streams).delete(@video.id)&.stop
    FileUtils.rm_rf([@dir, Hls::StreamManager.instance.cache.hls_dir(@video.id)])
  end

  test "an MPEG-4 video plays, and its picture and sound stay together after a seek" do
    assert_equal %w[mpeg4 mp3], @video.values_at(:video_codec, :audio_codec)
    get stream_hls_video_path(@video)
    assert_response :success

    [0, 12].each do |segment|
      get stream_hls_segment_video_path(@video, segment: segment)
      assert_response :success
      starts = %w[v:0 a:0].map { |stream| first_timestamp(response.body, stream) }
      assert_in_delta segment * Hls::StreamManager::SEGMENT_DURATION + 1.4, starts.min, 0.2
      assert_in_delta(*starts, 0.2)
    end
  end

  private

  def first_timestamp(bytes, stream)
    Tempfile.create(["segment", ".ts"], binmode: true) do |file|
      file.write(bytes)
      file.flush
      IO.popen(["ffprobe", "-v", "error", "-select_streams", stream, "-show_entries", "packet=pts_time", "-of", "csv=p=0", file.path], &:read)
        .scan(/[\d.]+/).map(&:to_f).min
    end
  end
end
