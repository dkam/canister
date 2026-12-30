class FailedJob
  CATEGORIES = %i[worker_died file_missing remote_unreachable app_bug other].freeze

  Bucket = Struct.new(:class_name, :exception_class, :sample_message,
                      :count, :category, :ids, :sample_id, :media_items,
                      :first_failed_at, :last_failed_at, keyword_init: true)

  def self.all
    SolidQueue::FailedExecution.includes(:job).order(created_at: :desc).map { |fe| new(fe) }
  end

  def self.find(id)
    new(SolidQueue::FailedExecution.includes(:job).find(id))
  end

  # The sample is the latest, because all has the newest first
  def self.grouped
    failed = all
    media_items = MediaItem.where(id: failed.filter_map(&:media_item_id).uniq).index_by(&:id)
    failed.group_by(&:bucket_key).map { |_key, members|
      sample = members.first
      Bucket.new(
        class_name:      sample.class_name,
        exception_class: sample.exception_class,
        sample_message:  sample.message,
        count:           members.size,
        category:        sample.category,
        ids:             members.map(&:id),
        sample_id:       sample.id,
        media_items:     members.filter_map { |fj| media_items[fj.media_item_id] }.uniq,
        first_failed_at: members.last.created_at,
        last_failed_at:  sample.created_at
      )
    }.sort_by { |b| [-b.count, b.class_name.to_s] }
  end

  # Re-enqueue failures caused by a worker dying mid-job (laptop sleep, prune,
  # missing process). The job never ran to completion and our jobs are
  # idempotent, so retrying is safe — a genuine crash-loop would resurface here
  # and can be discarded manually from /jobs.
  def self.retry_dead
    ids = all.select { |fj| fj.category == :worker_died }.map(&:id)
    retry_all(ids)
  end

  def self.retry_all(ids)
    jobs = SolidQueue::FailedExecution.where(id: ids).includes(:job).map(&:job)
    return 0 if jobs.empty?
    SolidQueue::FailedExecution.retry_all(jobs)
    jobs.size
  end

  def self.discard_all(ids)
    jobs = SolidQueue::FailedExecution.where(id: ids).includes(:job).map(&:job)
    return 0 if jobs.empty?
    SolidQueue::FailedExecution.discard_all_from_jobs(jobs)
    jobs.size
  end

  attr_reader :failed_execution

  delegate :id, :created_at, to: :failed_execution
  delegate :class_name, :arguments, :active_job_id, :queue_name, to: :job

  def initialize(failed_execution)
    @failed_execution = failed_execution
  end

  def job
    failed_execution.job
  end

  def exception_class = error["exception_class"]
  def message         = error["message"].to_s
  def backtrace       = Array(error["backtrace"])

  # Most jobs start with one. nil if it isn't an id, and it can be the id of something else.
  def media_item_id
    id = Array(arguments.is_a?(Hash) ? arguments["arguments"] : arguments).first
    id if id.is_a?(String)
  end

  def media_item = MediaItem.find_by(id: media_item_id)

  def app_backtrace
    root = Rails.root.to_s
    in_app = backtrace.select { |l| l.start_with?(root) }.map { |l| l.sub("#{root}/", "") }
    in_app.empty? ? backtrace.first(20) : in_app
  end

  def category
    case exception_class.to_s
    when /ProcessPrunedError|ProcessMissingError|ProcessExitError/
      :worker_died
    when "Errno::ENOENT"
      # FFMPEG::Movie raises it for an address that doesn't answer as well
      message.include?("the URL '") ? :remote_unreachable : :file_missing
    when /Net::OpenTimeout|Net::ReadTimeout|Errno::ECONNREFUSED|SocketError/
      :remote_unreachable
    when /NoMethodError|NameError|ArgumentError|TypeError|KeyError/
      :app_bug
    else
      :other
    end
  end

  def bucket_key
    [class_name, exception_class, normalized_message]
  end

  def retry!   = failed_execution.retry
  def discard! = failed_execution.discard

  private

  def error = failed_execution.error || {}

  def normalized_message
    msg = message.dup
    msg.gsub!(%r{https?://\S+}, "<url>")
    msg.gsub!(/\b[\w.-]+:\d+\b/, "<host>")
    msg.gsub!(/\bpid[\s:=]?\s*\d+/i, "pid <n>")
    msg.gsub!(/\d{4}-\d{2}-\d{2}[ T][\d:.+\-Z]+/, "<ts>")
    msg.gsub!(/\b\d{4,}\b/, "<n>")
    msg.gsub!(Rails.root.to_s, "<root>")
    msg[0, 200]
  end
end
