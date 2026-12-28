class RetryDeadJobsJob < ApplicationJob
  queue_as :default

  def perform
    count = FailedJob.retry_dead
    Rails.logger.info("RetryDeadJobsJob re-enqueued #{count} worker-died #{'job'.pluralize(count)}") if count.positive?
  end
end
