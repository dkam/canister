# How far one user has got in one video, and how many times they've finished it. It
# belongs to the video, so it doesn't matter which copy of the file was playing.
class Watch < ApplicationRecord
  # Stopping any earlier than this is only a look
  STARTED_AFTER = 10.0
  # Most people stop when the credits start
  FINISHED_AT = 0.9
  # Shorter videos still resume, but they'd crowd the films out of Continue watching
  WORTH_CONTINUING = 5.minutes

  belongs_to :user
  belongs_to :video

  scope :to_continue, -> {
    joins(:video)
      .where("media_items.duration >= ?", WORTH_CONTINUING.to_i)
      .where("watches.position >= ? AND watches.position < media_items.duration * ?", STARTED_AFTER, FINISHED_AT)
      .order(last_watched_at: :desc, id: :desc)
  }

  # Part-way through, of any length
  scope :in_progress, -> {
    joins(:video).where("watches.position >= ? AND (media_items.duration IS NULL OR watches.position < media_items.duration * ?)", STARTED_AFTER, FINISHED_AT)
  }

  # Watched to the end at least once, even if it has been started again since
  scope :finished, -> { where("watches.play_count > 0") }

  # Called with the position every few seconds as the video plays. Passing the point
  # where it counts as finished adds a play.
  def reached(seconds)
    with_lock do
      was_finished = finished?
      self.position = video.duration ? seconds.clamp(0, video.duration.to_f) : seconds
      self.play_count += 1 if finished? && !was_finished
      update!(last_watched_at: Time.current, continuing: true)
    end
  end

  # Someone said they've seen it, without playing it here
  def mark_finished
    update!(position: 0, play_count: [play_count, 1].max, last_watched_at: Time.current, continuing: true)
  end

  # Where to carry on from. Nil means the start.
  def resume_at
    position if position >= STARTED_AFTER && !finished?
  end

  def finished?
    video.duration.to_f.positive? && position >= video.duration * FINISHED_AT
  end

  def percent
    video.duration.to_f.positive? ? (position / video.duration.to_f * 100).round : 0
  end

  # Adds what another user record of the same person had watched
  def absorb(other)
    self.position = other.position if other.last_watched_at > last_watched_at
    update!(play_count: play_count + other.play_count, last_watched_at: [last_watched_at, other.last_watched_at].max)
  end
end
