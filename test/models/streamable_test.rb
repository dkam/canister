require "test_helper"

class StreamableTest < ActiveSupport::TestCaseWithoutFixtures
  def setup
    @video = Video.new(
      path: "/test/video.mp4",
      video_codec: "h264",
      audio_codec: "aac",
      title: "Test Video"
    )
    allow_file_to_exist
  end

  def allow_file_to_exist
    @video.define_singleton_method(:stream_file_exists?) { true }
  end

  def disallow_file_to_exist
    @video.define_singleton_method(:stream_file_exists?) { false }
  end

  test "available_streams includes direct stream for H264/AAC/MP4" do
    @video.update(path: "/test/video.mp4", video_codec: "h264", audio_codec: "aac")

    streams = @video.available_streams

    assert_equal 3, streams.length
    direct_stream = streams.find { |s| s[:kind] == :direct }
    assert_not_nil direct_stream
    assert_equal "Direct stream", direct_stream[:label]
    assert_equal "video/mp4", direct_stream[:mime_type]
    assert_equal :byte_range, direct_stream[:seek_mode]
    assert direct_stream[:video_copy]
    refute direct_stream[:audio_transcode]

    hls_stream = streams.find { |s| s[:kind] == :hls }
    assert_not_nil hls_stream
    assert_equal "HLS", hls_stream[:label]

    mp4_stream = streams.find { |s| s[:kind] == :progressive }
    assert_not_nil mp4_stream
  end

  test "available_streams includes direct stream for H264/MP3/MP4" do
    @video.update(path: "/test/video.mp4", video_codec: "h264", audio_codec: "mp3")

    streams = @video.available_streams

    assert_equal 3, streams.length
    direct_stream = streams.find { |s| s[:kind] == :direct }
    assert_not_nil direct_stream
    assert_equal "video/mp4", direct_stream[:mime_type]

    hls_stream = streams.find { |s| s[:kind] == :hls }
    assert_not_nil hls_stream
  end

  test "available_streams includes direct stream for H264/AAC/M4V" do
    @video.update(path: "/test/video.m4v", video_codec: "h264", audio_codec: "aac")

    streams = @video.available_streams

    direct_stream = streams.find { |s| s[:kind] == :direct }
    assert_not_nil direct_stream
    assert_equal "video/mp4", direct_stream[:mime_type]
  end

  test "available_streams includes direct stream for H264/AAC/MOV" do
    @video.update(path: "/test/video.mov", video_codec: "h264", audio_codec: "aac")

    streams = @video.available_streams

    direct_stream = streams.find { |s| s[:kind] == :direct }
    assert_not_nil direct_stream
    assert_equal "video/mp4", direct_stream[:mime_type]
  end

  test "available_streams includes direct stream for VP8/Opus/WebM" do
    @video.update(path: "/test/video.webm", video_codec: "vp8", audio_codec: "opus")

    streams = @video.available_streams

    assert_equal 3, streams.length
    direct_stream = streams.find { |s| s[:kind] == :direct }
    assert_not_nil direct_stream
    assert_equal "video/webm", direct_stream[:mime_type]
    assert_equal :byte_range, direct_stream[:seek_mode]

    hls_stream = streams.find { |s| s[:kind] == :hls }
    assert_not_nil hls_stream

    mp4_stream = streams.find { |s| s[:kind] == :progressive }
    assert_not_nil mp4_stream
  end

  test "available_streams includes direct stream for VP8/Vorbis/WebM" do
    @video.update(path: "/test/video.webm", video_codec: "vp8", audio_codec: "vorbis")

    streams = @video.available_streams

    direct_stream = streams.find { |s| s[:kind] == :direct }
    assert_not_nil direct_stream
    assert_equal "video/webm", direct_stream[:mime_type]
  end

  test "available_streams includes direct stream for VP9/Opus/WebM" do
    @video.update(path: "/test/video.webm", video_codec: "vp9", audio_codec: "opus")

    streams = @video.available_streams

    direct_stream = streams.find { |s| s[:kind] == :direct }
    assert_not_nil direct_stream
  end

  test "available_streams offers codecs only some browsers play, for the browser to decide" do
    {
      ["/test/video.mp4", "h264", "aac"] => 'video/mp4; codecs="avc1.640028, mp4a.40.2"',
      ["/test/video.mp4", "h264", "opus"] => 'video/mp4; codecs="avc1.640028, opus"',
      ["/test/video.mp4", "h264", "ac3"] => 'video/mp4; codecs="avc1.640028, ac-3"',
      ["/test/video.mp4", "hevc", "aac"] => 'video/mp4; codecs="hvc1.1.6.L120.B0, mp4a.40.2"',
      ["/test/video.mkv", "h264", "aac"] => 'video/x-matroska; codecs="avc1.640028, mp4a.40.2"',
      ["/test/video.webm", "vp9", "opus"] => 'video/webm; codecs="vp09.00.40.08, opus"',
      ["/test/video.mp4", "h264", nil] => 'video/mp4; codecs="avc1.640028"'
    }.each do |(path, video_codec, audio_codec), play_type|
      @video.assign_attributes(path: path, video_codec: video_codec, audio_codec: audio_codec)

      direct_stream = @video.available_streams.first
      assert_equal :direct, direct_stream[:kind], play_type
      assert_equal play_type, direct_stream[:play_type]
    end
  end

  test "available_streams never offers DTS directly" do
    @video.assign_attributes(path: "/test/video.mkv", video_codec: "h264", audio_codec: "dts")

    assert_equal [:hls, :progressive], @video.available_streams.map { |s| s[:kind] }
  end

  test "available_streams offers a transcode as H264/AAC whatever the source was" do
    @video.assign_attributes(path: "/test/video.avi", video_codec: "mpeg4", audio_codec: "wmav2")
    @video.define_singleton_method(:transcoded?) { true }

    direct_stream = @video.available_streams.first
    assert_equal :direct, direct_stream[:kind]
    assert_equal 'video/mp4; codecs="avc1.640028, mp4a.40.2"', direct_stream[:play_type]
  end

  test "available_streams offers remote files directly without asking the server for each one" do
    @video.library = Library.new(name: "Dav", path: "http://dav.test/", kind: "webdav")
    @video.path = "video.mp4"
    @video.singleton_class.remove_method(:stream_file_exists?)
    stub_request(:head, "http://dav.test/") # reachability probe

    assert_equal :direct, @video.available_streams.first[:kind]
    assert_not_requested :head, "http://dav.test/video.mp4"
  end

  test "available_streams excludes direct stream for H264/Opus/WebM (invalid video for container)" do
    @video.update(path: "/test/video.webm", video_codec: "h264", audio_codec: "opus")

    streams = @video.available_streams

    direct_stream = streams.find { |s| s[:kind] == :direct }
    assert_nil direct_stream
  end

  test "available_streams excludes direct stream for H264/Vorbis/MP4 (invalid audio for container)" do
    @video.update(path: "/test/video.mp4", video_codec: "h264", audio_codec: "vorbis")

    streams = @video.available_streams

    direct_stream = streams.find { |s| s[:kind] == :direct }
    assert_nil direct_stream
  end

  test "available_streams includes MP4 progressive stream for H264" do
    @video.update(video_codec: "h264", audio_codec: "aac")

    streams = @video.available_streams

    mp4_stream = streams.find { |s| s[:kind] == :progressive }
    assert_not_nil mp4_stream
    assert_equal "MP4 (H.264 copy)", mp4_stream[:label]
    assert_equal "video/mp4", mp4_stream[:mime_type]
    assert_equal :timestamp, mp4_stream[:seek_mode]
    assert mp4_stream[:video_copy]
    refute mp4_stream[:audio_transcode]
  end

  test "available_streams includes MP4 progressive stream for H264 with audio transcode" do
    @video.update(video_codec: "h264", audio_codec: "opus")

    streams = @video.available_streams

    mp4_stream = streams.find { |s| s[:kind] == :progressive }
    assert_not_nil mp4_stream
    assert_equal "MP4 (H.264 copy) AAC transcode", mp4_stream[:label]
    assert mp4_stream[:video_copy]
    assert mp4_stream[:audio_transcode]
  end

  test "available_streams includes MP4 progressive stream for H265" do
    @video.update(video_codec: "h265", audio_codec: "aac")

    streams = @video.available_streams

    mp4_stream = streams.find { |s| s[:kind] == :progressive }
    assert_not_nil mp4_stream
    assert_equal "MP4", mp4_stream[:label]
    refute mp4_stream[:video_copy]
    refute mp4_stream[:audio_transcode]
  end

  test "available_streams includes MP4 progressive stream for VP8 with audio transcode" do
    @video.update(video_codec: "vp8", audio_codec: "opus")

    streams = @video.available_streams

    mp4_stream = streams.find { |s| s[:kind] == :progressive }
    assert_not_nil mp4_stream
    assert_equal "MP4 AAC transcode", mp4_stream[:label]
    refute mp4_stream[:video_copy]
    assert mp4_stream[:audio_transcode]
  end

  test "available_streams includes MP4 progressive stream for VP9 with audio transcode" do
    @video.update(video_codec: "vp9", audio_codec: "vorbis")

    streams = @video.available_streams

    mp4_stream = streams.find { |s| s[:kind] == :progressive }
    assert_not_nil mp4_stream
    assert_equal "MP4 AAC transcode", mp4_stream[:label]
    refute mp4_stream[:video_copy]
    assert mp4_stream[:audio_transcode]
  end

  test "available_streams includes MP4 progressive stream for VP9 with AAC" do
    @video.update(video_codec: "vp9", audio_codec: "aac")

    streams = @video.available_streams

    mp4_stream = streams.find { |s| s[:kind] == :progressive }
    assert_not_nil mp4_stream
    assert_equal "MP4", mp4_stream[:label]
    refute mp4_stream[:video_copy]
    refute mp4_stream[:audio_transcode]
  end

  test "available_streams converts codecs that no browser plays" do
    %w[mpeg4 msmpeg4v3 mpeg2video wmv3].each do |codec|
      @video.assign_attributes(path: "/test/video.avi", video_codec: codec, audio_codec: "mp3")

      streams = @video.available_streams
      assert_equal [:hls, :progressive], streams.map { |s| s[:kind] }, codec
      assert streams.none? { |s| s[:video_copy] }, codec
    end
  end

  test "available_streams is empty until the video has been probed" do
    @video.assign_attributes(path: "/test/video.avi", video_codec: nil, audio_codec: nil)

    assert_empty @video.available_streams
  end

  test "available_streams includes MP4 progressive stream for AV1" do
    @video.update(video_codec: "av1", audio_codec: "aac")

    streams = @video.available_streams

    mp4_stream = streams.find { |s| s[:kind] == :progressive }
    assert_not_nil mp4_stream
    assert_equal "MP4", mp4_stream[:label]
    refute mp4_stream[:video_copy]
    refute mp4_stream[:audio_transcode]
  end

  test "available_streams handles missing audio codec" do
    @video.update(video_codec: "h264", audio_codec: "")

    streams = @video.available_streams

    assert_equal 3, streams.length
    direct_stream = streams.find { |s| s[:kind] == :direct }
    assert_not_nil direct_stream

    mp4_stream = streams.find { |s| s[:kind] == :progressive }
    assert_not_nil mp4_stream
    assert_equal "MP4 (H.264 copy)", mp4_stream[:label]
    assert mp4_stream[:audio_transcode]

    hls_stream = streams.find { |s| s[:kind] == :hls }
    assert_not_nil hls_stream
  end

  test "direct_streamable? returns true for H264/AAC/MP4" do
    @video.update(path: "/test/video.mp4", video_codec: "h264", audio_codec: "aac")
    @video.define_singleton_method(:stream_file_exists?) { true }

    assert @video.send(:direct_streamable?)
  end

  test "direct_streamable? returns true for H264/AAC/M4V" do
    @video.update(path: "/test/video.m4v", video_codec: "h264", audio_codec: "aac")
    @video.define_singleton_method(:stream_file_exists?) { true }

    assert @video.send(:direct_streamable?)
  end

  test "direct_streamable? returns true for H264/AAC/MOV" do
    @video.update(path: "/test/video.mov", video_codec: "h264", audio_codec: "aac")
    @video.define_singleton_method(:stream_file_exists?) { true }

    assert @video.send(:direct_streamable?)
  end

  test "direct_streamable? returns true for VP8/Opus/WebM" do
    @video.update(path: "/test/video.webm", video_codec: "vp8", audio_codec: "opus")
    @video.define_singleton_method(:stream_file_exists?) { true }

    assert @video.send(:direct_streamable?)
  end

  test "direct_streamable? returns false for H264/AAC/AVI" do
    @video.update(path: "/test/video.avi", video_codec: "h264", audio_codec: "aac")
    @video.define_singleton_method(:stream_file_exists?) { true }

    refute @video.send(:direct_streamable?)
  end

  test "direct_streamable? returns false for unsupported video codec" do
    @video.update(path: "/test/video.mp4", video_codec: "unreal", audio_codec: "aac")
    @video.define_singleton_method(:stream_file_exists?) { true }

    refute @video.send(:direct_streamable?)
  end

  test "direct_streamable? returns false when file doesn't exist" do
    @video.update(path: "/test/video.mp4", video_codec: "h264", audio_codec: "aac")
    disallow_file_to_exist

    refute @video.send(:direct_streamable?)
  end

  test "build_mp4_stream sets video_copy true for H264" do
    @video.update(video_codec: "h264", audio_codec: "aac")

    result = @video.send(:build_mp4_stream)

    assert_not_nil result
    assert result[:video_copy]
  end

  test "build_mp4_stream sets video_copy false for H265" do
    @video.update(video_codec: "h265", audio_codec: "aac")

    result = @video.send(:build_mp4_stream)

    assert_not_nil result
    refute result[:video_copy]
  end

  test "build_mp4_stream sets audio_copy true for AAC" do
    @video.update(video_codec: "h264", audio_codec: "aac")

    result = @video.send(:build_mp4_stream)

    assert_not_nil result
    refute result[:audio_transcode]
  end

  test "build_mp4_stream sets audio_copy true for MP3" do
    @video.update(video_codec: "h264", audio_codec: "mp3")

    result = @video.send(:build_mp4_stream)

    assert_not_nil result
    refute result[:audio_transcode]
  end

  test "build_mp4_stream sets audio_transcode true for Opus" do
    @video.update(video_codec: "h264", audio_codec: "opus")

    result = @video.send(:build_mp4_stream)

    assert_not_nil result
    assert result[:audio_transcode]
  end

  test "build_mp4_stream sets audio_transcode true for Vorbis" do
    @video.update(video_codec: "h264", audio_codec: "vorbis")

    result = @video.send(:build_mp4_stream)

    assert_not_nil result
    assert result[:audio_transcode]
  end

  test "build_mp4_stream sets audio_transcode true for missing audio" do
    @video.update(video_codec: "h264", audio_codec: "")

    result = @video.send(:build_mp4_stream)

    assert_not_nil result
    assert result[:audio_transcode]
    assert_equal "MP4 (H.264 copy)", result[:label]
  end

  test "build_mp4_stream label for H264 copy only" do
    @video.update(video_codec: "h264", audio_codec: "aac")

    result = @video.send(:build_mp4_stream)

    assert_equal "MP4 (H.264 copy)", result[:label]
  end

  test "build_mp4_stream label for H264 copy with audio transcode" do
    @video.update(video_codec: "h264", audio_codec: "opus")

    result = @video.send(:build_mp4_stream)

    assert_equal "MP4 (H.264 copy) AAC transcode", result[:label]
  end

  test "build_mp4_stream label for full transcode" do
    @video.update(video_codec: "h265", audio_codec: "aac")

    result = @video.send(:build_mp4_stream)

    assert_equal "MP4", result[:label]
  end

  test "build_mp4_stream label for audio transcode only" do
    @video.update(video_codec: "h265", audio_codec: "opus")

    result = @video.send(:build_mp4_stream)

    assert_equal "MP4 AAC transcode", result[:label]
  end

  test "build_hls_stream copies H264 video only when keyframes are grid-aligned" do
    @video.update(video_codec: "h264", audio_codec: "aac", hls_copy_safe: true)

    assert @video.send(:build_hls_stream)[:video_copy]
  end

  test "build_hls_stream transcodes H264 video when keyframes are not grid-aligned" do
    @video.update(video_codec: "h264", audio_codec: "aac", hls_copy_safe: false)

    refute @video.send(:build_hls_stream)[:video_copy]
  end

  test "build_hls_stream transcodes H264 video when copy safety is undetermined" do
    @video.update(video_codec: "h264", audio_codec: "aac", hls_copy_safe: nil)

    refute @video.send(:build_hls_stream)[:video_copy]
  end

  test "build_hls_stream never copies non-H264 video even when flagged copy-safe" do
    @video.update(video_codec: "vp9", audio_codec: "opus", hls_copy_safe: true)

    refute @video.send(:build_hls_stream)[:video_copy]
  end

  test "build_hls_stream copies the audio only along with the video" do
    @video.assign_attributes(video_codec: "h264", audio_codec: "aac", hls_copy_safe: true)
    refute @video.send(:build_hls_stream)[:audio_transcode]

    @video.hls_copy_safe = false
    assert @video.send(:build_hls_stream)[:audio_transcode]
  end
end
