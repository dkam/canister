require "test_helper"

class MarkerPromoterTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @dir = Pathname.new(Dir.mktmpdir("promote", Rails.root.join("tmp")))
    @clips = @dir.join("clips")
    @library_path = Library::CLIPS_PATH
    use_library_path(@clips.relative_path_from(Rails.root).to_s)

    film = @dir.join("films").tap(&:mkpath).join("it's a film.mkv").to_s
    assert system("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=64x36:rate=25:duration=10", "-f", "lavfi", "-i", "sine=duration=10",
      "-metadata", "title=Secret film", "-pix_fmt", "yuv420p10le", film)
    video = videos(:video)
    library = @films = Library.create!(name: "Films", kind: "local", path: @dir.join("films").relative_path_from(Rails.root).to_s)
    video.update_columns(path: "it's a film.mkv", library_id: library.id, duration: 10)
    @marker = video_markers(:marker)
    @marker.update!(title: "Car: chase/1", seconds: 2.5, end_seconds: 5, rating: 80, tags: [tags(:tag_1)], people: [people(:person)])
  end

  teardown do
    use_library_path(@library_path)
    FileUtils.rm_rf(@dir)
  end

  test "makes a video of its own that plays anywhere" do
    clip = nil
    assert_enqueued_with(job: GenerateScreenshotJob) { clip = MarkerPromoter.new(@marker).promote }

    assert_equal ["Car: chase/1", ["Tag 1"], [people(:person)], "Clips"], [clip.title, clip.tag_list, clip.people.to_a, clip.library.name]
    assert_equal 80, clip.rating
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
    assert_no_difference("Video.count") { ScanService.run(library_id: Library.clips.id) }
  end

  test "deleting the video deletes its file and keeps the marker, which can be made again" do
    clip = MarkerPromoter.new(@marker).promote
    MarkerPromoter.new(@marker.reload).demote

    refute Video.exists?(clip.id)
    assert_empty Dir.children(@clips)
    assert_nil @marker.reload.promoted_video
    assert MarkerPromoter.new(@marker).promote
  end

  test "goes in the clips folder of the library its film's library chooses" do
    @films.update!(clips_library: @films)
    clip = MarkerPromoter.new(VideoMarker.find(@marker.id)).promote

    assert_equal [@films, "clips"], [clip.library, File.dirname(clip.path)]
    assert_path_exists @dir.join("films", clip.path)
    refute_path_exists @clips

    assert_no_difference("Video.count") { ScanService.run(library_id: @films.id) }
    assert_equal ["Car: chase/1", ["Tag 1"], [people(:person)]], [clip.reload.title, clip.tag_list, clip.people.to_a]

    @films.update!(read_only: true)
    assert_equal Library.clips, @films.clips_destination
  end

  test "takes over the record if a scan found the file first" do
    promoter = MarkerPromoter.new(@marker)
    save = promoter.method(:save_video)
    promoter.define_singleton_method(:save_video) do |library, path, file|
      ScanService.run(library_id: library.id)
      save.call(library, path, file)
    end

    assert_difference("Video.count", 1) { promoter.promote }
    assert_equal ["Car: chase/1", 1, true], [@marker.reload.promoted_video.title, @marker.promoted_video.checksums.count, @marker.promoted_video.made_from_marker?]
  end

  test "moving a clip takes its file and keeps everything about it" do
    clip = MarkerPromoter.new(@marker).promote
    ClipMover.new(clip).move_to(@films)

    clip.reload
    assert_equal [@films, "clips"], [clip.library, File.dirname(clip.path)]
    assert_empty Dir.children(@clips)
    assert_equal [clip.path], Dir.glob("clips/*", base: @dir.join("films"))
    assert_equal ["Car: chase/1", ["Tag 1"], [people(:person)], @marker], [clip.title, clip.tag_list, clip.people.to_a, clip.source_marker]

    ClipMover.new(clip).move_to(Library.clips)
    assert_equal [clip.reload.path], Dir.children(@clips)
    refute_includes clip.path, "/"
  end

  test "a move that can't be done changes nothing" do
    film = @marker.video
    assert_raises(ClipMover::Error) { ClipMover.new(film).move_to(Library.clips) }
    assert_path_exists film.absolute_path

    clip = MarkerPromoter.new(@marker).promote
    taken = @dir.join("films/clips", clip.path)
    taken.dirname.mkpath
    taken.write("someone else's")
    assert_raises(ClipMover::Error) { ClipMover.new(clip).move_to(@films) }
    assert_equal "someone else's", taken.read

    taken.delete
    @films.update!(read_only: true)
    assert_raises(ClipMover::Error) { ClipMover.new(clip).move_to(@films) }
    assert_path_exists clip.reload.absolute_path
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
    Library.send(:remove_const, :CLIPS_PATH)
    Library.const_set(:CLIPS_PATH, path)
  end
end
