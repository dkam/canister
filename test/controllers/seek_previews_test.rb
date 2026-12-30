require "test_helper"

# Seek-bar previews: which videos get them by themselves, and asking for them on a video's page
class SeekPreviewsTest < ActionDispatch::IntegrationTest
  setup do
    @dir = Pathname.new(Dir.mktmpdir("seek", Rails.root.join("tmp")))
    assert system("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=160x90:rate=25:duration=10", "-pix_fmt", "yuv420p", "#{@dir}/film.mp4")
    @local = Library.create!(name: "Local", path: @dir.relative_path_from(Rails.root).to_s, kind: "local")
    @bucket = Library.create!(name: "Bucket", path: "s3://films", kind: "s3")
    @video = videos(:video)
    @video.update!(library: @local, path: "film.mp4", duration: 10, framerate: 25)
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "start off for S3 and Jellyfin, and on for the rest, until somebody chooses" do
    assert_equal({"local" => true, "webdav" => true, "http" => true, "s3" => false, "jellyfin" => false},
      %w[local webdav http s3 jellyfin].index_with { |kind| Library.new(kind: kind).seek_previews })

    get edit_library_path(@bucket)
    assert_select "input[type=checkbox][name='library[seek_previews]']:not([checked])"

    patch library_path(@bucket), params: {library: {seek_previews: "1"}}
    assert @bucket.reload.seek_previews
    patch library_path(@local), params: {library: {seek_previews: "0"}}
    refute @local.reload.seek_previews
  end

  test "scans and batches leave out libraries that don't build them" do
    assert_enqueued_with(job: GenerateSpriteJob, args: [@video.id]) { ScanService.generate_pictures(@video) }
    assert_enqueued_with(job: GenerateSpriteJob, args: [@video.id]) { BatchEnqueueJob.perform_now("sprites") }

    @local.update!(seek_previews: false)
    @video = Video.find(@video.id)
    assert_enqueued_with(job: GeneratePreviewJob, args: [@video.id]) do
      assert_no_enqueued_jobs(only: GenerateSpriteJob) { ScanService.generate_pictures(@video) }
    end
    queued = enqueued_jobs.size
    BatchEnqueueJob.perform_now("sprites")
    assert_empty enqueued_jobs.drop(queued).select { |job| job["arguments"] == [@video.id] }
  end

  test "a copy in a library that builds them is enough" do
    @video.update!(library: @bucket)
    refute_predicate Video.find(@video.id), :seek_previews?

    @video.media_files.create!(library: @local, path: "film.mp4")
    assert_predicate Video.find(@video.id), :seek_previews?
  end

  test "can be built from the video's page when the library doesn't" do
    @local.update!(seek_previews: false)
    get video_path(@video)
    assert_select "#seek-previews form[action=?]", video_seek_previews_path(@video)

    assert_enqueued_jobs(1, only: GenerateSpriteJob) { 2.times { post video_seek_previews_path(@video) } }
    assert_select "turbo-stream[target=seek-previews] [role=status]", /Building/

    perform_enqueued_jobs(only: GenerateSpriteJob)
    assert_nil @video.reload.seek_previews_build
    get video_path(@video)
    assert_select "#seek-previews [data-controller=scrubber]"
    assert_select "#seek-previews form", count: 0
  end

  test "opening the video's page hurries what's waiting for it" do
    waiting = SolidQueue::Job.enqueue(GenerateSpriteJob.new(@video.id))
    get video_path(@video)
    assert_response :success
    assert_operator waiting.ready_execution.reload.priority, :<, JobQueue::HURRIED_PRIORITY
  end

  test "says when it didn't work, and can be tried again" do
    # Not the only file, or the folder would look like a disk that isn't connected
    FileUtils.mv("#{@dir}/film.mp4", "#{@dir}/another.mp4")
    post video_seek_previews_path(@video)
    assert_raises(FfmpegCommand::Error) { perform_enqueued_jobs(only: GenerateSpriteJob) }

    get video_path(@video)
    assert_select "#seek-previews", /Couldn’t build/
    assert_select "#seek-previews button", "Try again"
    assert_enqueued_jobs(1, only: GenerateSpriteJob) { post video_seek_previews_path(@video) }
  end

  test "can be asked for again when a build never reported back" do
    @video.update_columns(seek_previews_build: "waiting", seek_previews_asked_at: 7.hours.ago)
    assert_enqueued_jobs(1, only: GenerateSpriteJob) { post video_seek_previews_path(@video) }
  end
end
