# For jobs that read a media file. If its library can't be reached, the job waits for that
# library in a queue that no worker takes from, so it holds up nothing else.
# ResumePausedJobsJob puts it back. A job for one missing file still fails.
module WaitsForLibrary
  extend ActiveSupport::Concern

  # How long to wait after each failure in a row, if reading the file went wrong but its
  # library answers. A network share can say for a while that all is well when it isn't.
  RETRY_DELAYS = [1.minute, 5.minutes, 15.minutes, 30.minutes].freeze

  # These come from a disk or network, and never mean that a file isn't there
  STORAGE_ERRORS = [
    Errno::ESTALE, Errno::EIO, Errno::ENOTCONN, Errno::ENODEV, Errno::ENXIO, Errno::EHOSTDOWN, Errno::EHOSTUNREACH,
    Errno::ENETUNREACH, Errno::ETIMEDOUT, Errno::ECONNREFUSED, Errno::ECONNRESET, Net::OpenTimeout, Net::ReadTimeout
  ].freeze
  # The same from FFmpeg, which only has words for them
  STORAGE_MESSAGES = /Stale file handle|Transport endpoint is not connected|Host is down/

  included { around_perform :wait_for_library }

  private

  # What the job reads. Override it if the first argument isn't the item's id.
  def media_item = MediaItem.find_by(id: arguments.first)

  def wait_for_library
    # It still has the waiting queue's name if it has been in one
    self.queue_name = JobQueue.working_queue(queue_name)
    file = media_item&.source
    library = file&.library
    return yield unless library
    return wait_in_line(library) if library.jobs_paused? || library.pause_jobs_if_unreachable

    begin
      yield
    rescue => error
      if library.pause_jobs_if_unreachable(fresh: true)
        Rails.logger.warn("#{self.class.name} will run again, as #{library.name} can't be reached: #{error.message}")
        wait_in_line(library)
      elsif (delay = RETRY_DELAYS[executions - 1]) && storage_failed?(error, file)
        retry_job(wait: delay, error: error)
      else
        raise
      end
    end
  end

  def wait_in_line(library)
    self.executions = 0 # waiting isn't a failure
    enqueue(queue: JobQueue.waiting_queue(queue_name, library.id))
  end

  def storage_failed?(error, file)
    return true if STORAGE_ERRORS.any? { |type| error.is_a?(type) } || error.message.scrub.match?(STORAGE_MESSAGES)

    case file.status
    when :unknown then true
    when :present then error.is_a?(Errno::ENOENT) # so it's back already
    end
  end
end
