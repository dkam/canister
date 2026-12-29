# A TV show. Its episodes are ordinary videos, each in one of its seasons.
#
# The same show can come from several servers. ShowSource remembers what each of them
# calls it, so a show that's been renamed here is still recognised.
class Show < ApplicationRecord
  include Taggable

  IDS = [:tvdb_id, :tmdb_id, :imdb_id].freeze

  has_one_attached :poster
  has_one_attached :backdrop
  has_many :seasons, dependent: :destroy
  has_many :episodes, through: :seasons
  has_many :sources, class_name: "ShowSource", dependent: :destroy

  validates :title, presence: true

  normalizes(*IDS, with: ->(id) { id.to_s.strip.presence })

  scope :rating, ->(rating) { where("shows.rating >= ?", Array(rating).first.to_i) }
  scope :untagged, ->(_value = nil) { where.missing(:taggings) }
  # Shows with every one of the tags
  scope :tags, ->(tag_ids) {
    tag_ids = Array(tag_ids).uniq
    tagged = Tagging.where(taggable_type: "Show", tag_id: tag_ids).group(:taggable_id).having("COUNT(DISTINCT tag_id) = ?", tag_ids.size)
    where(id: tagged.select(:taggable_id))
  }
  # Shows whose title has a word starting with each of these
  scope :named, ->(words) {
    words = words.to_s.split
    next none if words.empty?

    words.inject(all) do |shows, word|
      word = sanitize_sql_like(word)
      shows.where("shows.title LIKE ? ESCAPE '\\' OR shows.title LIKE ? ESCAPE '\\'", "#{word}%", "% #{word}%")
    end
  }

  # The show that a server is describing, from any server. Ids settle it. Without one
  # in common, it has to have the same name and not be from another year.
  def self.matching(title:, date: nil, **ids)
    ids = ids.slice(*IDS).compact_blank
    ids.each do |name, id|
      show = find_by(name => id)
      return show if show
    end

    where("shows.title = ? COLLATE NOCASE", title).order(:id).find do |show|
      ids.none? { |name, _| show[name].present? } && (date.nil? || show.date.nil? || show.date.year == date.year)
    end
  end

  # What a card says about each show, as [seasons, episodes]. Specials aren't a
  # season, and two versions of an episode are one.
  def self.counts(shows)
    counts = Video.joins(:season).where(seasons: {show_id: shows.map(&:id)}).group("seasons.show_id").pluck(
      "seasons.show_id",
      Arel.sql("COUNT(DISTINCT CASE WHEN seasons.number > 0 THEN seasons.id END)"),
      Arel.sql("COUNT(DISTINCT hex(seasons.id) || '/' || COALESCE(media_items.episode_number, hex(media_items.id)))")
    )
    counts.to_h { |id, seasons, episodes| [id, [seasons, episodes]] }
  end

  def display_title = title

  # The episode that lends the show a picture when it has none. Lists set it, so that
  # it isn't looked up for each show.
  attr_writer :stand_in

  def stand_in
    @stand_in = episodes.order(created_at: :desc, id: :desc).first unless defined?(@stand_in)
    @stand_in
  end

  # The specials first, so that Continue watching goes on from the last proper episode
  def mark_watched(user)
    transaction { seasons.sort_by { |season| season.number.to_i }.each { |season| season.mark_watched(user) } }
  end

  def mark_unwatched(user)
    user.watches.where(video_id: episodes.select(:id)).delete_all
  end

  def libraries
    Library.visible.where(id: MediaFile.where(media_item_id: episodes.select(:id)).select(:library_id)).order(:name)
  end

  # In the order to watch them: the specials, and anything without a number, go last
  def ordered_seasons
    seasons.sort_by { |season| [season.number.to_i.positive? ? 0 : 1, season.number || Float::INFINITY] }
  end
end
