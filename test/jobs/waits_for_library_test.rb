require "test_helper"
require "support/jellyfin_test_helper"

class WaitsForLibraryTest < ActiveSupport::TestCase
  include JellyfinTestHelper

  setup do
    @adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :solid_queue
    @worker = SolidQueue::Process.create!(kind: "Worker", pid: 1, name: "test", last_heartbeat_at: Time.current)
    @dir = Pathname.new(Dir.mktmpdir("waits", Rails.root.join("tmp")))
    @films, @photos = %w[films photos].map { |name| local_library(name) }
    @film, @photo = [@films, @photos].map { |library| picture(library, "one.png") }
    SolidQueue::Job.delete_all
  end

  teardown do
    ActiveJob::Base.queue_adapter = @adapter
    FileUtils.rm_rf(@dir)
  end

  test "jobs wait while the folder is empty, and other libraries' jobs carry on" do
    unmount(@films)
    [@film, @photo].each { |image| GenerateThumbnailJob.perform_later(image.id) }
    GeneratePreviewJob.perform_later(@film.id)
    work

    assert_predicate @photo.reload.thumbnail, :attached?
    assert_equal({pending: 0, paused: 2, running: 0, failed: 0}, counts)
    assert_equal({@films.id => 2}, JobQueue.paused_by_library)
    assert_empty JobQueue.pending_by_class
    assert_predicate @films.reload, :jobs_paused_empty?
    assert_not_predicate @photos.reload, :jobs_paused?
  end

  test "they go back where they were once the folder is back" do
    unmount(@films)
    GenerateThumbnailJob.perform_later(@film.id)
    GeneratePreviewJob.perform_later(@film.id)
    work
    ResumePausedJobsJob.perform_now
    assert_equal 2, counts[:paused]

    mount(@films)
    ResumePausedJobsJob.perform_now
    assert_not_predicate @films.reload, :jobs_paused?
    assert_equal [["long", 10], ["media", 0]], SolidQueue::ReadyExecution.where.not(queue_name: "default").pluck(:queue_name, :priority).sort
    assert_equal %w[long media], SolidQueue::Job.where(finished_at: nil).where.not(queue_name: "default").pluck(:queue_name).sort

    work(%w[media])
    assert_predicate @film.reload.thumbnail, :attached?
  end

  test "waiting twice doesn't lose the queue it came from" do
    GenerateThumbnailJob.perform_later(@film.id)
    2.times do
      unmount(@films)
      work
      assert_equal ["media.paused.#{@films.id}"], SolidQueue::ReadyExecution.where.not(queue_name: "default").pluck(:queue_name)
      mount(@films)
      ResumePausedJobsJob.perform_now
    end
    assert_equal ["media"], SolidQueue::ReadyExecution.where.not(queue_name: "default").pluck(:queue_name)
  end

  test "a job waits if the folder goes while it's running" do
    dropping = ->(_image) { unmount(@films); raise Errno::ENOENT }
    GenerateThumbnailJob.perform_later(@film.id)
    replace(ThumbnailService, :generate, dropping) { work }

    assert_equal [1, 0], counts.values_at(:paused, :failed)
    assert_equal 0, SolidQueue::Job.where(finished_at: nil).where.not(queue_name: "default").sole.arguments["executions"]
  end

  test "one missing file still fails" do
    picture(@films, "two.png")
    File.delete(@dir.join("films/one.png"))
    GenerateThumbnailJob.perform_later(@film.id)
    work

    assert_equal [0, 0, 1], counts.values_at(:pending, :paused, :failed)
    assert_not_predicate @films.reload, :jobs_paused?
  end

  test "a stale file is tried again later, but not for ever" do
    GenerateThumbnailJob.perform_later(@film.id)
    replace(ThumbnailService, :generate, ->(_image) { raise Errno::ESTALE }) do
      WaitsForLibrary::RETRY_DELAYS.each do |delay|
        work
        assert_in_delta delay.from_now, SolidQueue::ScheduledExecution.sole.scheduled_at, delay * 0.2
        SolidQueue::ScheduledExecution.sole.job.then { |job| travel_to(job.scheduled_at + 1) }
        SolidQueue::ScheduledExecution.dispatch_next_batch(10)
      end
      work
    end

    assert_equal [0, 0, 1], counts.values_at(:pending, :paused, :failed)
  end

  test "FFmpeg's words for a stale file count as well" do
    job = GeneratePreviewJob.new(@film.id)
    assert job.send(:storage_failed?, FfmpegCommand::Error.new("Couldn't (exit 140): one.mkv: Stale file handle"), @film.source)
    assert_not job.send(:storage_failed?, FfmpegCommand::Error.new("Invalid data found"), @film.source)
  end

  test "a video whose length can't be read isn't taken for one without a length" do
    video = Video.create!(library: @films, path: "film.mp4")
    ProbeVideoJob.perform_later(video.id)
    replace(ProbeVideoJob, :ffprobe, ->(_path) { unmount(@films); {} }) { work }

    assert_equal [1, 0], counts.values_at(:paused, :failed)
  end

  test "a preview isn't kept without the parts that couldn't be read" do
    video = Video.create!(library: @films, path: "film.mp4", duration: 60)
    FileUtils.cp(@dir.join("films/one.png"), @dir.join("films/film.mp4"))
    cuts = 0
    cut = lambda do |_video, to:, **|
      next File.write(to, "part") if (cuts += 1) < 5

      unmount(@films)
      raise VideoCutter::Error, "gone"
    end
    GeneratePreviewJob.perform_later(video.id)
    replace(VideoCutter, :cut, cut) { work }

    assert_equal 5, cuts
    assert_equal [1, 0], counts.values_at(:paused, :failed)
    assert_not_predicate video.reload.preview_clip, :attached?
  end

  test "a copy in another library is used instead of waiting" do
    FileUtils.cp(@dir.join("films/one.png"), @dir.join("photos/copy.png"))
    @film.media_files.create!(library: @photos, path: "copy.png")
    unmount(@films)
    GenerateThumbnailJob.perform_later(@film.id)
    work

    assert_predicate @film.reload.thumbnail, :attached?
    assert_equal 0, counts[:paused]
  end

  test "a marker's jobs wait for its video's library" do
    marker = Video.create!(library: @films, path: "film.mp4").video_markers.create!(seconds: 1)
    unmount(@films)
    work

    assert_equal ["GenerateMarkerClipJob"], JobQueue.paused.map { |ready| ready.job.class_name }
    assert_equal marker.id, JobQueue.paused.sole.job.arguments["arguments"].first
  end

  test "opening a video's page leaves its waiting jobs alone" do
    video = Video.create!(library: @films, path: "film.mp4")
    unmount(@films)
    GenerateSpriteJob.perform_later(video.id)
    work
    JobQueue.hurry(video)

    assert_equal 1, counts[:paused]
  end

  test "jobs don't wait for a library that has been deleted" do
    unmount(@films)
    GenerateThumbnailJob.perform_later(@film.id)
    work
    @films.reload.destroy!
    ResumePausedJobsJob.perform_now
    work

    assert_equal({pending: 0, paused: 0, running: 0, failed: 0}, counts)
  end

  test "Canister's own clips folder can be empty" do
    assert_nil Library.clips.backend.outage
  end

  test "a server that doesn't answer pauses its library until it does" do
    library = Library.create!(name: "Web", kind: "http", path: "http://web.test/")
    image = Image.create!(library: library, path: "one.png")
    down = stub_request(:any, /web\.test/).to_timeout
    GenerateThumbnailJob.perform_later(image.id)
    work
    assert_predicate library.reload, :jobs_paused_not_answering?

    ResumePausedJobsJob.perform_now
    assert_predicate library.reload, :jobs_paused?

    remove_request_stub(down)
    stub_request(:head, /web\.test/).to_return(status: 200)
    travel 6.minutes
    ResumePausedJobsJob.perform_now
    assert_not_predicate library.reload, :jobs_paused?
    assert_equal ["media"], SolidQueue::ReadyExecution.where.not(queue_name: "default").pluck(:queue_name)
  end

  test "being signed out of a Jellyfin server is a reason of its own" do
    library = signed_in_server(access_token: nil).add_library(VIEW_ID, "Movies")
    assert_equal :signed_out, library.backend.outage
  end

  test "a kind that was never supported doesn't pause anything" do
    assert_nil Library.new(name: "Plex", kind: "plex", path: "x").backend.outage
  end

  private

  def local_library(name)
    @dir.join(name).mkpath
    Library.create!(name: name, kind: "local", path: @dir.join(name).relative_path_from(Rails.root).to_s)
  end

  def picture(library, name)
    Vips::Image.black(8, 8).write_to_file(@dir.join(library.name, name).to_s)
    Image.create!(library: library, path: name)
  end

  # Leaves an empty folder, as unmounting does
  def unmount(library)
    @dir.join(library.name).rename(@dir.join("#{library.name}-disk"))
    @dir.join(library.name).mkdir
  end

  def mount(library)
    @dir.join(library.name).rmdir
    @dir.join("#{library.name}-disk").rename(@dir.join(library.name))
  end

  # Without the page updates that saving a record queues
  def counts
    SolidQueue::ReadyExecution.queued_as("default").delete_all
    JobQueue.counts
  end

  # Does all the work a worker would. Failures are recorded and then raised.
  def work(queues = %w[media long])
    while (claimed = SolidQueue::ReadyExecution.claim(queues, 10, @worker.id)).any?
      claimed.each do |execution|
        execution.perform
      rescue StandardError
        nil
      end
    end
  end

  def replace(object, name, body)
    original = object.method(name)
    object.define_singleton_method(name) { |*arguments, **options| body.call(*arguments, **options) }
    yield
  ensure
    object.define_singleton_method(name, original)
  end
end
