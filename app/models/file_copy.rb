# A video's file on its way to another library. CopyFileJob does the copying, and the
# row is deleted once the file has become a MediaFile there.
#
# bytes_copied is only saved after those bytes have been flushed to the disk, so a copy
# can always carry on from it after a crash.
class FileCopy < ApplicationRecord
  # How long to wait after each failure in a row before trying again. After the last, the
  # copy is paused until somebody resumes it.
  RETRY_DELAYS = [10.seconds, 30.seconds, 2.minutes, 5.minutes, 15.minutes, 30.minutes].freeze

  belongs_to :media_item
  belongs_to :library
  belongs_to :source_file, class_name: "MediaFile", optional: true

  enum :status, {waiting: "waiting", running: "running", paused: "paused"}

  # Why it last stopped
  enum :problem, {
    unreadable: "unreadable", not_allowed: "not_allowed", source_gone: "source_gone", changed: "changed",
    mismatch: "mismatch", no_space: "no_space", name_taken: "name_taken", unwritable: "unwritable"
  }, prefix: true

  validates :path, presence: true
  validates :path, uniqueness: {scope: :library_id, message: "is already being copied there from another video"}
  validates :media_item_id, uniqueness: {scope: :library_id}
  validate :library_takes_copies, on: :create

  before_validation(on: :create) { self.active_at ||= Time.current }
  after_destroy_commit :delete_partial

  # Where a copy of the item can go: anywhere writable that doesn't have one yet
  def self.destinations(item)
    return Library.none if copyable_files(item).empty?

    Library.takes_copies.where.not(id: item.media_files.select(:library_id))
      .where.not(id: where(media_item: item).select(:library_id)).order(:name)
  end

  # The copy of the item to read from. A local one is quickest.
  def self.source_for(item)
    files = MediaFile.local_first(copyable_files(item))
    files.find(&:readable?) || files.first
  end

  def self.copyable_files(item)
    item.media_files.includes(:library).select { |file| file.backend.copyable? }
  end

  def self.start(item, library)
    source = source_for(item)
    copy = new(media_item: item, library: library, source_file: source, path: safe_path(source&.path))
    copy.enqueue if copy.save
    copy
  end

  # Keeps the folders the file is in. The path can come from somebody else's server, so
  # it mustn't be able to lead out of the library, and a scan has to be able to see it.
  def self.safe_path(path)
    path.to_s.delete("\0").split("/").map { |name| name.sub(/\A[.\s]+/, "") }.reject(&:empty?).join("/")
  end

  def enqueue(wait: nil)
    CopyFileJob.set(wait: wait).perform_later(id)
  end

  def resume
    return unless resumable?

    update!(status: "waiting", failures: 0, active_at: Time.current)
    enqueue
  end

  # A copy whose worker was killed never says so. A second job for the same copy does no
  # harm: see #claim.
  def resumable?
    paused? || (running? && active_at.before?(2.minutes.ago)) || (waiting? && active_at.before?(1.hour.ago))
  end

  # Makes this process the only one working on the copy. Any other finds out in #reached.
  def claim
    token = SecureRandom.hex(8)
    claimed = self.class.where(id: id).where.not(status: "paused")
      .update_all(status: "running", run: token, active_at: Time.current, updated_at: Time.current)
    reload if claimed == 1
  end

  # Saves how far it has got. False once it's been cancelled or another process has it.
  def reached(bytes)
    values = {bytes_copied: bytes, active_at: Time.current}
    values[:failures] = 0 if bytes > bytes_copied
    held = mine.update_all(values) == 1
    return false unless held

    self.bytes_copied = bytes
    broadcast
    true
  end

  def held?
    mine.exists?
  end

  # Stops for now. It tries again by itself if waiting could help.
  def stop(problem, retrying: false)
    wait = RETRY_DELAYS[failures_so_far] if retrying
    values = {status: wait ? "waiting" : "paused", problem: problem, failures: failures_so_far + 1, run: nil,
              active_at: Time.current + (wait || 0)}
    return unless mine.update_all(values) == 1

    reload
    enqueue(wait: wait) if wait
    broadcast
  end

  def partial_path
    library.backend.absolute_path(File.join(File.dirname(path), ".canister-#{id}.part"))
  end

  def final_path
    library.backend.absolute_path(path)
  end

  def percent
    size.to_i.positive? ? (bytes_copied * 100 / size) : 0
  end

  # Only the progress, so it never disturbs the player
  def broadcast
    [media_item, "file_copies"].each do |stream|
      broadcast_replace_to stream, target: ActionView::RecordIdentifier.dom_id(self), partial: "file_copies/copy", locals: {copy: self}
    end
  end

  def broadcast_done
    broadcast_replace_to media_item, target: ActionView::RecordIdentifier.dom_id(self), partial: "file_copies/done", locals: {copy: self}
    broadcast_remove_to "file_copies", target: "#{ActionView::RecordIdentifier.dom_id(self)}_row"
  end

  private

  def mine
    self.class.where(id: id, run: run).where.not(run: nil)
  end

  # Progress resets this in the database, not here
  def failures_so_far
    self.class.where(id: id).pick(:failures).to_i
  end

  def library_takes_copies
    errors.add(:library, "can’t take copies") unless library&.takes_copies?
  end

  def delete_partial
    FileUtils.rm_f(partial_path) if library.local?
  rescue SystemCallError => e
    Rails.logger.warn("Could not delete #{partial_path}: #{e.message}")
  end
end
