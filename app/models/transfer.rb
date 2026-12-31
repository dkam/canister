# A video on its way to a device, being watched or downloaded. A player asks for a film in
# many pieces and a download can be cut off and carry on, and all of that is one Transfer.
#
# It counts what Canister has sent, which isn't quite what has arrived: a proxy in front of
# it can take in more than the device has. A problem with writing this down never stops the video.
class Transfer < ApplicationRecord
  # Something is on its way if there was a sign of it this recently. The web server hangs
  # up on a device that takes nothing for 10 seconds, and players say where they are every
  # 10 seconds or so.
  QUIET_AFTER = 30.seconds
  # A download that ended without saying so, because Canister was restarted
  LOST_AFTER = 5.minutes
  # A later request is a new viewing. A download that asks for the rest is always the same.
  CONTINUES_WITHIN = 10.minutes
  KEPT = 7.days
  # Long enough to even out the bursts that a player asks in
  MEASURED_OVER = 5.seconds

  belongs_to :video
  belongs_to :user, optional: true

  enum :kind, {stream: "stream", download: "download"}
  # The file itself, FFmpeg's output, or a bucket's own address, where nothing can be seen
  enum :via, {file: "file", conversion: "conversion", bucket: "bucket"}, prefix: true

  # Where its user is in the video, if it's playing. See Activity.
  attr_accessor :watch

  # A request for a video, from the byte it starts at. Nil if it couldn't be written down.
  def self.start(video:, viewer:, kind:, size: nil, from: nil, via: :file)
    transfer = where(video: video, viewer: viewer.key, kind: kind, finished_at: nil).order(active_at: :desc).first
    transfer = nil unless transfer&.continues?(from)
    unless transfer
      where(active_at: ...KEPT.ago).delete_all
      transfer = new(video: video, viewer: viewer.key, kind: kind)
    end
    transfer.begin_run(user: viewer.user, client: viewer.name, size: size, position: from, via: via)
    transfer
  rescue ActiveRecord::ActiveRecordError => e
    Rails.error.report(e, handled: true, severity: :warning)
    nil
  end

  def continues?(from)
    active_at.after?(CONTINUES_WITHIN.ago) || (download? && from.to_i.positive?)
  end

  def begin_run(**details)
    now = Time.current
    if new_record? || active_at < QUIET_AFTER.ago
      self.rate = nil
      self.measured_at = now
      self.measured_bytes = bytes_sent
    end
    @own_run = SecureRandom.hex(4)
    update!(run: @own_run, active_at: now, cut_off_at: nil, **details)
  end

  # Bytes went out, up to a position in the file. ended: true if the request got all it
  # asked for, and false if it was cut off.
  #
  # A phone that lost its connection can be back before the old request notices, so only
  # the latest request says where the transfer is.
  def sent(bytes, position: nil, ended: nil)
    with_lock do
      now = Time.current
      self.bytes_sent += bytes
      self.active_at = now if bytes.positive?
      measure(now)
      if run == @own_run
        self.position = position
        self.finished_at = now if download? && ended && position == size
        self.cut_off_at = now if download? && ended == false
      end
      save!
    end
  rescue ActiveRecord::RecordNotFound
    # The video was deleted meanwhile
  rescue ActiveRecord::ActiveRecordError => e
    Rails.error.report(e, handled: true, severity: :warning)
  end

  # :sending, :playing (from what the device already has), :stalled, :cut_off, :finished or
  # :ended. Nobody can tell how a download from a bucket went, only that it began.
  def state
    return :finished if finished_at?
    return :cut_off if cut_off_at?
    return :sending if active_at.after?(QUIET_AFTER.ago)
    return (watch ? :playing : :ended) if stream? || via_bucket?

    active_at.after?(LOST_AFTER.ago) ? :stalled : :cut_off
  end

  def current? = state.in?([:sending, :playing, :stalled])

  # How much of the file has gone out. For a stream, that's further than it has played.
  def percent
    (position * 100 / size).clamp(0, 100) if position && size&.positive?
  end

  # Bytes a second over the last few. Nil when nothing is moving or it's too soon to say.
  def current_rate = (rate if state == :sending)

  # A guess, from the speed at the moment
  def seconds_left
    ((size - position) / current_rate).round if download? && size && position && current_rate&.positive?
  end

  private

  def measure(now)
    elapsed = now - measured_at
    return if elapsed < MEASURED_OVER

    self.rate = (bytes_sent - measured_bytes) / elapsed
    self.measured_at = now
    self.measured_bytes = bytes_sent
  end
end
