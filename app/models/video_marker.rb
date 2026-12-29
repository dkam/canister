# A spot in a video worth jumping to, or a stretch of one if it has an end.
# Only the time is required, so a marker can be dropped now and described later.
class VideoMarker < ApplicationRecord
  include Taggable

  TIME = /\A(?:(?:(\d+):)?(\d+):)?(\d+(?:\.\d+)?)\z/

  belongs_to :video, touch: true
  has_and_belongs_to_many :people

  scoped_search on: [:title, :video_id]
  scoped_search relation: :video, on: :title

  validates :seconds, numericality: {greater_than_or_equal_to: 0}
  validates :end_seconds, numericality: {greater_than: :seconds, message: "must be after the start"}, allow_nil: true, if: :seconds

  # What to call it when there's no title
  def label
    title.presence || (people + tags).filter_map(&:name).join(", ").presence || "Marker"
  end

  # Times as people write them, such as 1:02:03.5
  def start_time
    format_time(seconds)
  end

  def start_time=(text)
    self.seconds = parse_time(text)
  end

  def end_time
    format_time(end_seconds)
  end

  def end_time=(text)
    self.end_seconds = parse_time(text)
  end

  def stream_file_path
    File.join(Canister::STASH_MARKERS_DIRECTORY, video.checksum, "#{seconds.to_i}.mp4")
  end

  def stream_preview_path
    File.join(Canister::STASH_MARKERS_DIRECTORY, video.checksum, "#{seconds.to_i}.webp")
  end

  private

  def format_time(value)
    return unless value

    # Keep the fraction, so saving the form doesn't move the marker
    minutes, secs = value.round(3).divmod(60)
    hours, minutes = minutes.to_i.divmod(60)
    secs = format("%06.3f", secs).sub(/\.?0+\z/, "")
    hours.positive? ? format("%d:%02d:%s", hours, minutes, secs) : "#{minutes}:#{secs}"
  end

  # Anything unreadable is passed on as it is, for validation to refuse
  def parse_time(text)
    text = text.to_s.strip
    return if text.empty?

    match = TIME.match(text)
    return text unless match

    match[1].to_i * 3600 + match[2].to_i * 60 + match[3].to_d
  end
end
