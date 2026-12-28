class ApplicationJob < ActiveJob::Base
  # A record can be deleted between enqueue and perform (e.g. a video removed
  # from the library while its preview job was queued). Retrying won't help —
  # log and drop instead of accumulating noise in failed_executions.
  discard_on ActiveRecord::RecordNotFound do |job, error|
    Rails.logger.info("Discarded #{job.class.name}(#{job.arguments.inspect}): #{error.message}")
  end
end
