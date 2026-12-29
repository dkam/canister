require "test_helper"

class MarkerPromoterTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @dir = Pathname.new(Dir.mktmpdir("promote", Rails.root.join("tmp")))
    @clips = @dir.join("clips")
    @library_path = MarkerPromoter::LIBRARY_PATH
    use_library_path(@clips.relative_path_from(Rails.root).to_s)

    film = @dir.join("it's a film.mkv").to_s
    assert system("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=64x36:rate=25:duration=10", "-f", "lavfi", "-i", "sine=duration=10",
      "-metadata", "title=Secret film", "-pix_fmt", "yuv420p10le", film)
    video = videos(:video)
    library = Library.create!(name: "Films", kind: "local", path: @dir.relative_path_from(Rails.root).to_s)
    video.update_columns(path: "it's a film.mkv", library_id: library.id, duration: 10)
    @marker = video_markers(:marker)
    @marker.update!(title: "Car: chase/1", seconds: 2.5, end_seconds: 5, tags: [tags(:tag_1)], people: [people(:person)])
  end

  teardown do
    use_library_path(@library_path)
    FileUtils.rm_rf(@dir)
  end

  test "makes a video of its own that plays anywhere" do
    clip = nil
    assert_enqueued_with(job: GenerateScreenshotJob) { clip = MarkerPromoter.new(@marker).promote }

    assert_equal ["Car: chase/1", ["Tag 1"], [people(:person)], "Clips"], [clip.title, clip.tag_list, clip.people.to_a, clip.library.name]
    assert_equal ["h264", "aac"], [clip.video_codec, clip.audio_codec]
    assert_in_delta 2.5, clip.duration, 0.1
    assert_equal [clip.path], Dir.children(@clips)
    assert_equal [clip, @marker], [@marker.reload.promoted_video, clip.source_marker]

    details = `ffprobe -v error -show_entries stream=pix_fmt:format_tags=title -of default=nw=1 #{clip.absolute_path}`
    assert_includes details, "pix_fmt=yuv420p\n"
    refute_includes details, "Secret film"
  end

  test "a scan of the clips doesn't add it twice" do
    MarkerPromoter.new(@marker).promote
    assert_no_difference("Video.count") { ScanService.run(library_id: MarkerPromoter.library.id) }
  end

  test "deleting the video deletes its file and keeps the marker, which can be made again" do
    clip = MarkerPromoter.new(@marker).promote
    MarkerPromoter.new(@marker.reload).demote

    refute Video.exists?(clip.id)
    assert_empty Dir.children(@clips)
    assert_nil @marker.reload.promoted_video
    assert MarkerPromoter.new(@marker).promote
  end

  test "deleting the marker keeps the video" do
    clip = MarkerPromoter.new(@marker).promote
    @marker.reload.destroy!
    assert Video.exists?(clip.id)
  end

  test "a failure leaves nothing behind, and the marker says so" do
    @marker.video.update_columns(path: "gone.mkv")

    assert_raises(VideoCutter::Error) { PromoteMarkerJob.perform_now(@marker.id) }

    assert_empty Dir.children(@clips)
    assert_predicate @marker.reload, :promotion_failed?
  end

  private

  def use_library_path(path)
    MarkerPromoter.send(:remove_const, :LIBRARY_PATH)
    MarkerPromoter.const_set(:LIBRARY_PATH, path)
  end
end
