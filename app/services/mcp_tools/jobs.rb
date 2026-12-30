class McpTools::Jobs < McpTools::Base
  tool_name "list_jobs"
  reads "Jobs", "What the job worker is doing: scans and copies with their progress, the jobs running and waiting, and the failed ones grouped by error, with the videos or images they were for."

  LIMIT = 20

  def answer
    failed = FailedJob.grouped
    {
      counts: JobQueue.counts,
      scans: Scan.unfinished.includes(library: :latest_scan).map { |scan| {library: scan.library.name, **scan_of(scan.library)} },
      copies: FileCopy.includes(:media_item, :library).order(:created_at).limit(LIMIT).map { |copy| copy_of(copy) },
      running: SolidQueue::ClaimedExecution.includes(:job).order(:created_at).limit(LIMIT).map { |execution|
        {job: execution.job.class_name, arguments: arguments_of(execution.job.arguments), since: execution.created_at}
      },
      waiting: JobQueue.pending_by_class.to_h,
      failed: failed.first(LIMIT).map { |bucket|
        {job: bucket.class_name, error: bucket.exception_class, message: bucket.sample_message, times: bucket.count, kind: bucket.category,
         first_failed_at: bucket.first_failed_at, last_failed_at: bucket.last_failed_at,
         for: bucket.media_items.first(LIMIT).map { |item| {id: item.id, title: item.full_title} }.presence}.compact
      },
      other_failures: (failed.size - LIMIT if failed.size > LIMIT)
    }.compact
  end

  private

  def copy_of(copy)
    {video_id: copy.media_item_id, title: copy.media_item.display_title, to: copy.library.name, state: copy.status,
     problem: copy.problem, percent: copy.percent}.compact
  end

  # Mostly ids. A page update's are whole pieces of HTML, so those are left out.
  def arguments_of(arguments)
    arguments = arguments["arguments"] if arguments.is_a?(Hash)
    Array(arguments).select { |value| value.is_a?(Numeric) || (value.is_a?(String) && value.length <= 200) }.first(3)
  end
end
