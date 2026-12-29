# What is waiting and running in Solid Queue
module JobQueue
  # Ready to run, scheduled for later, or held up by another job
  PENDING = [SolidQueue::ReadyExecution, SolidQueue::ScheduledExecution, SolidQueue::BlockedExecution].freeze

  module_function

  def counts
    {
      pending: PENDING.sum(&:count),
      running: SolidQueue::ClaimedExecution.count,
      failed: SolidQueue::FailedExecution.count
    }
  end

  # Most first
  def pending_by_class
    PENDING.flat_map { |scope| scope.joins(:job).group("solid_queue_jobs.class_name").count.to_a }
      .each_with_object(Hash.new(0)) { |(name, count), counts| counts[name] += count }
      .sort_by { |_name, count| -count }
  end
end
