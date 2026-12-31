class McpTools::Status < McpTools::Base
  tool_name "canister_status"
  reads "Canister's status", "Which build is running, whether the job worker is alive, and how many jobs, scans and errors there are. A good place to start."

  def answer
    {
      version: Canister::VERSION,
      revision: Rails.configuration.x.revision,
      # An empty hash if it was never set
      built_at: Rails.configuration.x.built_at.presence,
      time: Time.current,
      jobs: JobQueue.counts,
      workers: workers,
      scans_in_progress: Scan.unfinished.count,
      streams_and_downloads: ::Activity.new.current.size,
      errors_in_the_last_day: ErrorReport.where(last_seen_at: 1.day.ago..).count,
      libraries: Library.visible.count,
      videos: Video.count,
      images: Image.count
    }.compact
  end

  private

  # A worker that has stopped keeps its row for a while, so its last sign of life matters
  def workers
    SolidQueue::Process.order(:created_at).map do |process|
      {kind: process.kind, queues: process.metadata.to_h["queues"], last_sign_of_life: process.last_heartbeat_at}.compact
    end
  end
end
