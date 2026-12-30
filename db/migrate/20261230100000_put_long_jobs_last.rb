# Jobs keep the queue and priority they were added with, so the ones already waiting are
# moved to where their classes now put new ones. The hover previews that failed because the
# film was 10-bit get another go.
class PutLongJobsLast < ActiveRecord::Migration[8.1]
  PRIORITIES = {"CastCheckJob" => 0, "PromoteMarkerJob" => 0, "GeneratePreviewJob" => 10, "TranscodeJob" => 20,
    "GenerateSpriteJob" => 30}.freeze

  def up
    # The queue has a database of its own, which a new install may not have yet
    return unless SolidQueue::Job.connection.table_exists?("solid_queue_jobs")

    PRIORITIES.each do |name, priority|
      jobs = SolidQueue::Job.where(class_name: name, finished_at: nil)
      SolidQueue::Job.transaction do
        SolidQueue::ReadyExecution.where(job_id: jobs.select(:id)).update_all(queue_name: "long", priority: priority)
        jobs.update_all(queue_name: "long", priority: priority)
      end
    end

    failed = SolidQueue::FailedExecution.joins(:job).where(solid_queue_jobs: {class_name: "GeneratePreviewJob"})
      .where("error LIKE '%ffmpeg preview concat failed%'")
    SolidQueue::FailedExecution.retry_all(SolidQueue::Job.where(id: failed.pluck(:job_id)).to_a) if failed.any?
  end

  def down
  end
end
