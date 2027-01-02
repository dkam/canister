# A spot in a video worth jumping to, or a stretch of one if it has an end.
# Only the time is required, so a marker can be dropped now and described later.
class VideoMarker < ApplicationRecord
  include Filterable
  include Taggable

  TIME = /\A(?:(?:(\d+):)?(\d+):)?(\d+(?:\.\d+)?)\z/

  belongs_to :video, touch: true
  has_and_belongs_to_many :people
  has_one_attached :clip
  # Only if somebody picked a frame, which is at picture_seconds
  has_one_attached :picture

  # The video made from this marker, if one has been
  belongs_to :promoted_video, class_name: "Video", optional: true
  enum :promotion, {waiting: "waiting", failed: "failed"}, prefix: true

  # Every tag, and every person, not just any of them
  scope :tags, ->(tag_ids) {
    tag_ids.inject(all) { |markers, id| markers.where(id: Tagging.where(taggable_type: "VideoMarker", tag_id: id).select(:taggable_id)) }
  }
  scope :filter_people, ->(person_ids) {
    person_ids.inject(all) { |markers, id| markers.where(id: unscoped.joins(:people).where(people: {id: id}).select(:id)) }
  }

  scope :rating, ->(rating) { where("video_markers.rating >= ?", Array(rating).first.to_i) }

  # Each word has to be in the marker's title, its video's, or the name of a tag or person,
  # whichever of their names it is
  scope :matching, ->(query) {
    query.split.inject(all) do |markers, word|
      like = "%#{sanitize_sql_like(word)}%"
      markers.where(id: unscoped.left_joins(:video, :tags, :people).where(<<~SQL, like: like).select(:id))
        video_markers.title LIKE :like ESCAPE '\\' OR media_items.title LIKE :like ESCAPE '\\'
        OR media_items.parsed_title LIKE :like ESCAPE '\\'
        OR tags.name LIKE :like ESCAPE '\\' OR people.name LIKE :like ESCAPE '\\'
        OR people.id IN (SELECT person_id FROM person_aliases WHERE name LIKE :like ESCAPE '\\')
      SQL
    end
  }

  validates :seconds, numericality: {greater_than_or_equal_to: 0}
  validates :end_seconds, numericality: {greater_than: :seconds, message: "must be after the start"}, allow_nil: true, if: :seconds

  after_commit -> { GenerateMarkerClipJob.perform_later(id) }, on: [:create, :update],
    if: -> { saved_change_to_seconds? || saved_change_to_end_seconds? }

  after_commit :change_picture, on: [:create, :update], if: :saved_change_to_picture_seconds?

  # The same as label, for sorting
  LABEL_SQL = <<~SQL.squish
    COALESCE(NULLIF(TRIM(video_markers.title), ''), (SELECT GROUP_CONCAT(name, ', ') FROM (
      SELECT people.name FROM people JOIN people_video_markers ON people_video_markers.person_id = people.id
        WHERE people_video_markers.video_marker_id = video_markers.id
      UNION ALL
      SELECT tags.name FROM tags JOIN taggings ON taggings.tag_id = tags.id
        WHERE taggings.taggable_type = 'VideoMarker' AND taggings.taggable_id = video_markers.id
    )), 'Marker')
  SQL

  # What to call it when there's no title
  def label
    title.presence || (people + tags).filter_map(&:name).join(", ").presence || "Marker"
  end

  # Where to stop when playing only this. A spot gets a few seconds.
  def play_until
    end_seconds || seconds + GenerateMarkerClipService::SPOT_SECONDS
  end

  def start_promotion
    return if promoted_video || promotion_waiting?

    update_columns(promotion: "waiting")
    PromoteMarkerJob.perform_later(id)
  end

  # For its own page, the page of the video it's in, and whoever is waiting to share it
  def broadcast_promotion
    broadcast_replace_to video, target: ActionView::RecordIdentifier.dom_id(self, :promotion),
      partial: "video_markers/promotion", locals: {marker: reload}
    # The page that waits for it to be made, to share it
    broadcast_refresh_to self, :share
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

  private

  def change_picture
    return picture.purge_later unless picture_seconds

    GenerateMarkerPictureJob.set(priority: JobQueue::HURRIED_PRIORITY).perform_later(id)
  end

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
