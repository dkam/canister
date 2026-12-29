class JobsController < ApplicationController
  rescue_from ActiveRecord::RecordNotFound, with: :handle_missing

  def status
    render json: helpers.queue_counts
  end

  def index
    @counts  = helpers.queue_counts
    @running = SolidQueue::ClaimedExecution.includes(:job).order(:created_at).to_a
    @pending_by_class = pending_by_class
    @scans   = Scan.unfinished.includes(:library).order(:created_at).select(&:active?)
    @copies  = FileCopy.includes(:media_item, :library, source_file: :library).order(:created_at)
    @buckets = FailedJob.grouped
    @total   = @buckets.sum(&:count)
  end

  def show
    @failed_job = FailedJob.find(params[:id])
  end

  def run_task
    notice =
      case params[:name]
      when "scan_all"
        count = Library.visible.count
        Library.visible.find_each(&:scan)
        "Scanning #{count} #{'library'.pluralize(count)}."
      when *BatchEnqueueJob::KINDS
        BatchEnqueueJob.perform_later(params[:name])
        "Queued batch: #{params[:name]}."
      when "cleanup"
        CleanupOrphansJob.perform_later
        "Queued orphan cleanup."
      else
        return redirect_to jobs_path, alert: "Unknown task: #{params[:name]}"
      end
    redirect_to jobs_path, notice: notice
  end

  def retry
    count = FailedJob.retry_all(ids_param)
    redirect_to jobs_path, notice: "Re-enqueued #{count} #{'job'.pluralize(count)}."
  end

  def destroy
    count = FailedJob.discard_all(ids_param)
    redirect_to jobs_path, notice: "Discarded #{count} #{'job'.pluralize(count)}."
  end

  private

  def ids_param
    Array(params[:ids].presence || params[:id]).map(&:to_i).reject(&:zero?)
  end

  # Counts of pending work (ready + scheduled + blocked) grouped by job class.
  def pending_by_class
    [SolidQueue::ReadyExecution, SolidQueue::ScheduledExecution, SolidQueue::BlockedExecution]
      .flat_map { |scope| scope.joins(:job).group("solid_queue_jobs.class_name").count.to_a }
      .each_with_object(Hash.new(0)) { |(klass, n), h| h[klass] += n }
      .sort_by { |_klass, n| -n }
  end

  def handle_missing
    redirect_to jobs_path, alert: "That job no longer exists."
  end
end
