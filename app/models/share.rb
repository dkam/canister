# A link that shows one video to anyone who has it, until it expires or is removed.
#
# The token is the only thing that lets them in, and every request asks for it: the page,
# the video, the download and what the link's preview card is made of. So expiry and
# removal cut off all of them at once.
#
# A link is handed out once it's ready. Messaging apps fetch the card a single time, so
# its picture and its small copy of the video have to be there first. See SharePreparer.
class Share < ApplicationRecord
  # How long a link can last, in days
  LASTS = [1, 7, 30].freeze
  DEFAULT_LASTS = 7
  # Preparing a short video takes seconds, so it can go ahead of the long jobs
  QUICK_SECONDS = 2.minutes.to_i

  belongs_to :video
  has_secure_token :token, length: 32

  # For the preview card
  has_one_attached :picture
  has_one_attached :preview
  # Only for a video that browsers can't be relied on to play as it is
  has_one_attached :converted

  enum :state, {waiting: "waiting", ready: "ready", failed: "failed"}

  scope :live, -> { where(expires_at: nil).or(where(expires_at: Time.current..)) }
  scope :expired, -> { where(expires_at: ...Time.current) }

  before_validation -> { self.title = title.to_s.strip.presence || video&.full_title }
  validates :title, length: {maximum: 200}
  validate -> { errors.add(:base, "This video can’t be shared") }, on: :create, unless: -> { video && Share.allowed?(video) }

  after_create_commit :enqueue

  # Somebody else's server may not let this account download from it
  def self.allowed?(video) = video.library.nil? || video.backend.copyable?

  # Nil for a link that nobody should get an answer from
  def self.find_by_link(token)
    live.ready.find_by(token: token) if token.is_a?(String) && token.present?
  end

  def prepare_again
    update!(state: :waiting)
    enqueue
  end

  # days: "" for never
  def lasts=(days)
    self.expires_at = days.present? ? LASTS.find { |choice| choice == days.to_i }.then { |choice| (choice || DEFAULT_LASTS).days.from_now } : nil
  end

  def played
    self.class.where(id: id).update_all(["play_count = play_count + 1, last_played_at = ?", Time.current])
  end

  # What the page plays and what is downloaded
  def file_size = converted.attached? ? converted.byte_size : video.stream_file_size

  def file_type = converted.attached? ? "video/mp4" : video.direct_mime_type

  def file_name
    extension = (converted.attached? || video.transcoded?) ? ".mp4" : File.extname(video.source_path).downcase
    ActiveStorage::Filename.new("#{title}#{extension}").sanitized
  end

  def each_file_chunk(range, &)
    converted.attached? ? self.class.each_blob_chunk(converted, range, &) : video.each_stream_chunk(range, &)
  end

  # The bytes of an inclusive Range of a stored file, without loading it whole
  def self.each_blob_chunk(blob, range, size: 1.megabyte, &block)
    return enum_for(:each_blob_chunk, blob, range, size: size) unless block

    range.step(size) { |from| yield blob.download_chunk(from..[from + size - 1, range.end].min) }
  end

  # Refreshes the page instead of sending the link to it, because the worker doesn't know
  # the address that Canister is reached at
  def broadcast_state
    broadcast_refresh_to video, :shares
  end

  private

  def enqueue
    quick = video.local? && video.duration.to_f.between?(0.1, QUICK_SECONDS)
    PrepareShareJob.set(queue: quick ? :media : :long).perform_later(id)
  end
end
