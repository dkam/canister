# The latest scan of a library. ScanJob does the scanning, and asks here between files
# whether to carry on. Each new scan is a new row, so a job left over from an earlier one
# finds its row gone and does nothing.
#
# A scan only ever adds. One that ended early says nothing about the files it didn't get
# to, so never use a scan to decide that a file is missing.
class Scan < ApplicationRecord
  # How often the count is saved and shown
  SAVE_EVERY = 1.second

  belongs_to :library

  enum :status, {waiting: "waiting", running: "running", stopped: "stopped", finished: "finished", failed: "failed"}

  scope :unfinished, -> { where(status: [:waiting, :running]) }

  # Starts one, unless the library is already being scanned
  def self.start(library)
    current = find_by(library: library)
    return current if current&.active?

    job = ScanJob.new
    scan = transaction do
      current&.destroy!
      create!(library: library, active_job_id: job.job_id)
    end
    job.arguments = [library.id, scan.id]
    job.enqueue
    scan.announce
    scan
  rescue ActiveRecord::RecordNotUnique
    find_by!(library: library) # somebody else has just started one
  end

  # Waiting or running, with a job to do it. The job can be missing if the queue was
  # cleared by hand, and then only a new scan would get anywhere.
  def active?
    (waiting? || running?) && SolidQueue::Job.exists?(active_job_id: active_job_id, finished_at: nil)
  end

  def interrupted?
    (waiting? || running?) && !active?
  end

  # For the job, which starts again from the top after a restart. False if there's
  # nothing to do because the scan was stopped.
  def claim
    claimed = row.where.not(status: [:stopped, :finished]).update_all(status: :running, total: nil, done: 0, updated_at: Time.current)
    return false unless claimed == 1

    reload
    announce
    true
  end

  def listed(total)
    self.total = total
    save_progress
  end

  # Asked before each file, with how many are done. False once it's been stopped.
  def continue?(done)
    self.done = done
    # A job's queries are cached, and this answer changes in another process
    unless self.class.uncached { row.running.exists? }
      row.update_all(done: done)
      announce
      return false
    end

    save_progress if @saved_at.nil? || @saved_at.before?(SAVE_EVERY.ago)
    true
  end

  # Works on a scan that hasn't started too, as its job then finds it stopped
  def stop
    finish_as(:stopped, from: [:waiting, :running])
  end

  def finish
    finish_as(:finished, from: :running, done: total.to_i)
  end

  def fail
    finish_as(:failed, from: :running, done: done)
  end

  def percent
    total.to_i.positive? ? (done * 100 / total) : 0
  end

  # Has the pages that show scans reload, as more changes on them than the count
  def announce
    broadcast_refresh_to library
    broadcast_refresh_to "scans"
  end

  private

  def row = self.class.where(id: id)

  def finish_as(status, from:, **values)
    return unless row.where(status: from).update_all(status: status, updated_at: Time.current, **values) == 1

    reload
    announce
  end

  def save_progress
    @saved_at = Time.current
    row.update_all(total: total, done: done, updated_at: @saved_at)
    [library, "scans"].each do |stream|
      broadcast_replace_to stream, target: ActionView::RecordIdentifier.dom_id(self), partial: "scans/scan", locals: {scan: self}
    end
  end
end
