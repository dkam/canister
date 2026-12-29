# Work on media files goes to "media" if it's quick, or to "long" (config/queue.yml). The
# lowest priority runs first. In "long" that's what somebody asked for (0), then hover
# previews (10), transcodes (20) and seek-bar previews (30), which read whole films.
class ApplicationJob < ActiveJob::Base
  # A record can be deleted between enqueue and perform (e.g. a video removed
  # from the library while its preview job was queued). Retrying won't help —
  # log and drop instead of accumulating noise in failed_executions.
  discard_on ActiveRecord::RecordNotFound do |job, error|
    Rails.logger.info("Discarded #{job.class.name}(#{job.arguments.inspect}): #{error.message}")
  end
end
