require "test_helper"

class JobQueueTest < ActiveSupport::TestCase
  setup do
    @video = videos(:video)
    @other = Video.create!(title: "Other", path: "other.mp4")
  end

  test "quick jobs come before hover previews, and seek-bar previews come last" do
    [GenerateSpriteJob, GeneratePreviewJob, GenerateScreenshotJob, ProbeVideoJob].each { |job| add(job, @video) }

    assert_equal %w[ProbeVideoJob GenerateScreenshotJob GeneratePreviewJob GenerateSpriteJob], order(%w[media long])
    # The thread that's kept for quick work never takes the others
    assert_equal %w[ProbeVideoJob GenerateScreenshotJob], order(%w[media])
  end

  test "hurrying a video moves its jobs to the front, and adds none" do
    [@other, @video].each { |video| [GenerateScreenshotJob, GeneratePreviewJob, GenerateSpriteJob].each { |job| add(job, video) } }

    assert_no_difference(-> { SolidQueue::Job.count }) { 2.times { JobQueue.hurry(@video) } }
    assert_equal [["GenerateScreenshotJob", @video.id], ["GeneratePreviewJob", @video.id], ["GenerateScreenshotJob", @other.id]],
      claimable(%w[media]).map { |job| [job.class_name, job.arguments["arguments"].first] }
    assert_equal [@video.id, @other.id], claimable(%w[long]).select { |job| job.class_name == "GenerateSpriteJob" }.map { |job| job.arguments["arguments"].first }

    # The latest goes first
    JobQueue.hurry(@other)
    assert_equal @other.id, claimable(%w[media]).first.arguments["arguments"].first
  end

  test "a job that's interrupted keeps its place" do
    add(GenerateSpriteJob, @other)
    job = add(GenerateSpriteJob, @video)
    JobQueue.hurry(@video)
    process = SolidQueue::Process.create!(kind: "Worker", pid: 1, name: "test", last_heartbeat_at: Time.current)
    SolidQueue::ReadyExecution.claim(%w[long], 1, process.id)
    assert_predicate job.reload, :claimed?

    process.deregister
    assert_equal job, claimable(%w[long]).first
  end

  test "the update moves the jobs that were already waiting, and retries the 10-bit previews" do
    require Rails.root.join("db/migrate/20261230100000_put_long_jobs_last")
    # As they were added before
    sprite, preview, shot = [GenerateSpriteJob, GeneratePreviewJob, GenerateScreenshotJob].map do |job|
      add(job, @video).tap { |added| JobQueue.move([added.id], queue_name: "media", priority: 0) }
    end
    failed = add(GeneratePreviewJob, @other).tap { |added| JobQueue.move([added.id], queue_name: "media", priority: 0) }
    failed.ready_execution.destroy!
    failed.reload.failed_with(RuntimeError.new("ffmpeg preview concat failed: pid 5170 exit 183"))

    PutLongJobsLast.new.up
    assert_equal [shot, preview, failed, sprite], claimable(%w[media long])
    assert_equal 0, SolidQueue::FailedExecution.count
  end

  private

  def add(job, video) = SolidQueue::Job.enqueue(job.new(video.id))

  def claimable(queues)
    SolidQueue::QueueSelector.new(queues, SolidQueue::ReadyExecution).scoped_relations.flat_map { |ready| ready.ordered.map(&:job) }
  end

  def order(queues) = claimable(queues).map(&:class_name)
end
