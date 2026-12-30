# Runs every minute, and lets a library's waiting jobs go once its files can be reached
class ResumePausedJobsJob < ApplicationJob
  queue_as :default

  def perform
    Library.jobs_paused.find_each do |library|
      library.resume_jobs_if_reachable
    rescue => e
      Rails.error.report(e, handled: true, context: {library: library.name})
    end

    # Whose library has been deleted, or came back just as they started waiting
    (JobQueue.paused_by_library.keys - Library.jobs_paused.ids).each { |id| JobQueue.release(id) }
  end
end
