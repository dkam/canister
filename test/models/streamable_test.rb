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

  test "available_streams excludes direct stream for H264/Opus/MP4 (invalid audio for container)" do
    @video.update(path: "/test/video.mp4", video_codec: "h264", audio_codec: "opus")

    streams = @video.available_streams

    direct_stream = streams.find { |s| s[:kind] == :direct }
    assert_nil direct_stream
  end

  test "available_streams excludes direct stream for H264/Opus/WebM (invalid video for container)" do
    @video.update(path: "/test/video.webm", video_codec: "h264", audio_codec: "opus")

    streams = @video.available_streams

    direct_stream = streams.find { |s| s[:kind] == :direct }
    assert_nil direct_stream
  end

  test "available_streams excludes direct stream for H264/AAC/MKV (invalid container for browser)" do
    @video.update(path: "/test/video.mkv", video_codec: "h264", audio_codec: "aac")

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

  test "available_streams excludes MP4 progressive stream for unsupported video codec" do
    @video.update(video_codec: "unreal", audio_codec: "aac")

    streams = @video.available_streams

    mp4_stream = streams.find { |s| s[:kind] == :progressive }
    assert_nil mp4_stream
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

    assert_equal 2, streams.length
    direct_stream = streams.find { |s| s[:kind] == :direct }
    assert_nil direct_stream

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

  test "direct_streamable? returns false for H264/Opus/MP4" do
    @video.update(path: "/test/video.mp4", video_codec: "h264", audio_codec: "opus")
    @video.define_singleton_method(:stream_file_exists?) { true }

    refute @video.send(:direct_streamable?)
  end

  test "direct_streamable? returns false for H264/AAC/MKV" do
    @video.update(path: "/test/video.mkv", video_codec: "h264", audio_codec: "aac")
    @video.define_singleton_method(:stream_file_exists?) { true }

    refute @video.send(:direct_streamable?)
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

  test "build_mp4_stream returns nil for unsupported video codec" do
    @video.update(video_codec: "unreal", audio_codec: "aac")

    result = @video.send(:build_mp4_stream)

    assert_nil result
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
end
