# What is waiting and running in Solid Queue
module JobQueue
  # Ready to run, scheduled for later, or held up by another job
  PENDING = [SolidQueue::ReadyExecution, SolidQueue::ScheduledExecution, SolidQueue::BlockedExecution].freeze

  # What a video's page shows, and the queue to hurry it in. A hover preview is short
  # enough for the thread that's kept for quick work. Seek-bar previews aren't.
  HURRIED = {"ProbeVideoJob" => "media", "GenerateScreenshotJob" => "media", "GeneratePreviewJob" => "media",
    "GenerateSpriteJob" => "long"}.freeze
  # Ahead of any priority that a job class has
  HURRIED_PRIORITY = -20

  # Jobs that wait for a library to come back are in "long.paused.<library's id>", say. No
  # worker takes from a queue with such a name. See WaitsForLibrary.
  PAUSED = ".paused."

  module_function

  def waiting_queue(queue, library_id) = "#{working_queue(queue)}#{PAUSED}#{library_id}"

  def working_queue(queue) = queue.split(PAUSED).first

  # How many jobs wait for each library, by its id
  def paused_by_library
    paused.group(:queue_name).count.each_with_object(Hash.new(0)) do |(queue, count), counts|
      counts[queue.split(PAUSED).last] += count
    end
  end

  # Puts a library's waiting jobs back where they were
  def release(library_id)
    SolidQueue::Job.transaction do
      paused.where("queue_name LIKE ?", "%#{PAUSED}#{library_id}").distinct.pluck(:queue_name).each do |queue|
        place = {queue_name: working_queue(queue)}
        SolidQueue::Job.where(queue_name: queue, finished_at: nil).update_all(place)
        SolidQueue::ReadyExecution.where(queue_name: queue).update_all(place)
      end
    end
  end

  def paused = SolidQueue::ReadyExecution.where("solid_queue_ready_executions.queue_name LIKE ?", "%#{PAUSED}%")

  # Moves the jobs that are waiting for a video to the front, ahead of any moved before.
  # It adds none. The page still opens if the queue is too busy to change.
  def hurry(video)
    waiting = SolidQueue::ReadyExecution.joins(:job)
      .where(solid_queue_jobs: {class_name: HURRIED.keys})
      .where("json_extract(solid_queue_jobs.arguments, '$.arguments[0]') = ?", video.id)
      .where.not(id: paused)
      .pluck(:job_id, "solid_queue_jobs.class_name")
    return if waiting.empty?

    priority = [SolidQueue::ReadyExecution.minimum(:priority).to_i, HURRIED_PRIORITY].min - 1
    waiting.group_by { |_id, name| HURRIED[name] }.each do |queue, jobs|
      move(jobs.map(&:first), queue_name: queue, priority: priority)
    end
  rescue ActiveRecord::ActiveRecordError => e
    Rails.error.report(e, handled: true, context: {video_id: video.id})
  end

  # On the job as well, which is where they're read from if it's interrupted
  def move(job_ids, **place)
    SolidQueue::Job.transaction do
      SolidQueue::Job.where(id: job_ids).update_all(place)
      SolidQueue::ReadyExecution.where(job_id: job_ids).update_all(place)
    end
  end

  def counts
    waiting = paused.count
    {
      pending: PENDING.sum(&:count) - waiting,
      paused: waiting,
      running: SolidQueue::ClaimedExecution.count,
      failed: SolidQueue::FailedExecution.count
    }
  end

  # Most first, without those that are paused
  def pending_by_class
    PENDING.flat_map { |scope| (scope == SolidQueue::ReadyExecution ? scope.where.not(id: paused) : scope).joins(:job).group("solid_queue_jobs.class_name").count.to_a }
      .each_with_object(Hash.new(0)) { |(name, count), counts| counts[name] += count }
      .sort_by { |_name, count| -count }
  end
end
