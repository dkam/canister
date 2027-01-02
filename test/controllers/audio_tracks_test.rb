require "test_helper"

# A file with the sound in two languages, where a browser would play only the first
class AudioTracksTest < ActionDispatch::IntegrationTest
  setup do
    @dir = Dir.mktmpdir("audio", Rails.root.join("tmp"))
    # The Spanish is a low note and the English a high one, so they can be told apart
    assert system("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=160x90:rate=25:duration=6",
      "-f", "lavfi", "-i", "sine=frequency=200:duration=6", "-f", "lavfi", "-i", "sine=frequency=3000:duration=6",
      "-map", "0:v", "-map", "1:a", "-map", "2:a", "-c:v", "libx264", "-c:a:0", "aac", "-c:a:1", "ac3",
      "-metadata:s:a:0", "language=spa", "-metadata:s:a:1", "language=eng", "-disposition:a:0", "default", "-disposition:a:1", "0", "#{@dir}/dual.mkv")
    library = Library.create!(name: "Dual", kind: "local", path: Pathname.new(@dir).relative_path_from(Rails.root).to_s)
    @video = Video.create!(title: "Dual", path: "dual.mkv", library: library)
    @video.probe!
  end

  teardown do
    streams = Hls::StreamManager.instance.instance_variable_get(:@streams)
    streams.keys.grep(/\A#{@video.id}/).each { |key| streams.delete(key).stop }
    FileUtils.rm_rf([@dir, *Hls::SegmentCache.dirs_of(@video.id)])
  end

  test "each track has its own streams, and only the first can be the original file" do
    spanish, english = choices
    assert_equal ["Spanish · AAC mono", "English · AC3 mono"], [spanish, english].pluck("label")
    assert_equal [true, false], [spanish, english].pluck("default")
    assert_equal ["Direct stream", "HLS", "MP4 (H.264 copy)"], spanish["streams"].pluck("label")
    assert_equal ["HLS", "MP4 (H.264 copy) AAC transcode"], english["streams"].pluck("label")
    assert_equal ["/videos/#{@video.id}/stream_hls?audio=2", "/videos/#{@video.id}/stream_mp4?audio=2"], english["streams"].pluck("url")
  end

  test "HLS plays the track that was asked for, and keeps the two apart" do
    assert_operator loudness_above_1khz(hls_segment(2)), :>, loudness_above_1khz(hls_segment(1)) + 20
    assert_equal 2, Hls::SegmentCache.dirs_of(@video.id).size
  end

  test "the MP4 plays the track that was asked for" do
    spanish, english = [1, 2].map do |track|
      get stream_mp4_video_path(@video, audio: track)
      assert_response :success
      response.body
    end
    assert_operator loudness_above_1khz(english), :>, loudness_above_1khz(spanish) + 20
  end

  test "a number that isn't an audio track is refused" do
    [0, 9, "1;ls"].each do |track|
      get stream_hls_video_path(@video, audio: track)
      assert_response :not_found
      get stream_mp4_video_path(@video, audio: track)
      assert_response :not_found
    end
  end

  test "opening the page of an older video finds its tracks" do
    @video.update_columns(tracks: nil)
    get video_path(@video)
    assert_response :success
    assert_equal 2, @video.reload.audio_tracks.size
    player = css_select("#video-player").first
    assert_nil player["data-player-audio-url-value"]
    assert_equal ["Spanish · AAC mono", "English · AC3 mono"], JSON.parse(player["data-player-audio-choices-value"]).pluck("label")
  end

  test "there's no menu for a single track" do
    @video.update_columns(tracks: @video.tracks.first(2))
    assert_empty choices
  end

  test "a default track that isn't first can't be played from the file" do
    tracks = @video.tracks.map { |track| (track["type"] == "audio") ? track.merge("default" => track["index"] == 2) : track }
    @video.update_columns(tracks: tracks)
    assert_equal [false, true], choices.pluck("default")
    assert_equal [true, false], choices.map { |choice| choice["streams"].pluck("label").include?("Direct stream") }
  end

  private

  def choices
    get video_audio_tracks_path(@video)
    assert_response :success
    response.parsed_body
  end

  def hls_segment(track)
    get stream_hls_video_path(@video, audio: track)
    assert_response :success
    address = response.body.lines.find { |line| line.include?("stream_hls/0") }.strip
    assert_includes address, "audio=#{track}"
    get address
    assert_response :success
    response.body
  end

  # In decibels
  def loudness_above_1khz(bytes)
    Tempfile.create("sound", binmode: true) do |file|
      file.write(bytes)
      file.flush
      output, = Open3.capture2e("ffmpeg", "-hide_banner", "-i", file.path, "-vn", "-af", "highpass=f=1000,highpass=f=1000,volumedetect", "-f", "null", "-")
      output[/mean_volume: (\S+)/, 1].to_f
    end
  end
end
