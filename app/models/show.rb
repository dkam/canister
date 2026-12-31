# A TV show. Its episodes are ordinary videos, each in one of its seasons.
#
# The same show can come from several servers. ShowSource remembers what each of them
# calls it, so a show that's been renamed here is still recognised.
class Show < ApplicationRecord
  include Taggable

  IDS = [:tvdb_id, :tmdb_id, :imdb_id].freeze

  # What TMDB says about it, in tmdb and each season's own. Whatever else is known about the
  # show comes first. TMDB's terms are said to allow keeping it for six months, so it's
  # fetched again before that, or forgotten.
  REFRESH_AFTER = 5.months
  KEEP_FOR = 6.months
  # Enough for everyone in most shows
  CAST = 40
  # Whose certificates to show
  COUNTRY = "US"
  # When it started
  DATE_SQL = "COALESCE(shows.date, json_extract(shows.tmdb, '$.date'))"
  NEWEST_EPISODE_SQL = "(SELECT MAX(media_items.created_at) FROM media_items JOIN seasons ON seasons.id = media_items.season_id WHERE seasons.show_id = shows.id)"

  # How the look for it ended, as for a film (Video#movie_match)
  enum :tmdb_match, {found: "found", picked: "picked", unsure: "unsure", nothing: "nothing", removed: "removed"}, prefix: true
  scope :needing_a_pick, -> { where(tmdb_match: %w[unsure nothing]) }
  # Those that TMDB hasn't been asked about, or not since their newest episode came
  scope :to_look_up, -> {
    where(<<~SQL.squish)
      shows.tmdb_match IS NULL OR (shows.tmdb_match != 'removed' AND
        ((shows.tmdb_match IN ('found', 'picked') AND shows.tmdb IS NULL) OR #{NEWEST_EPISODE_SQL} > shows.tmdb_looked_at))
    SQL
  }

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

    # Not by TMDB's title: "Shameless" isn't the show whose files say "Shameless US"
    where("COALESCE(shows.former_title, shows.title) = ? COLLATE NOCASE", title).order(:id).find do |show|
      ids.none? { |name, _| show[name].present? } && (date.nil? || show.known_date.nil? || show.known_date.year == date.year)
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

  # Asks TMDB about every show it needs to, or those in one library
  def self.look_up(library = nil)
    return unless Setting.current.tmdb

    shows = to_look_up
    shows = shows.where(id: Season.where(id: Video.library_id(library.id).select(:season_id)).select(:show_id)) if library
    shows.ids.each { |id| MatchShowJob.perform_later(id) }
  end

  def self.tmdb_date(date)
    Date.iso8601(date.to_s)
  rescue Date::Error
    nil
  end

  # Takes what Tmdb::Client#show answers. match: "found", or "picked" if somebody chose it
  def match_tmdb(answer, match: "found", looked_at: Time.current)
    transaction do
      retitle(answer["name"].presence)
      update!(tmdb: tmdb_details(answer), tmdb_id: answer["id"], tmdb_match: match, tmdb_guesses: nil, tmdb_looked_at: looked_at)
      seasons.each { |season| season.update!(tmdb: tmdb_season(answer["season/#{season.number}"])) }
    end
    tmdb_changed
  end

  def guess_tmdb(reason, shows, looked_at: Time.current)
    drop_tmdb(tmdb_match: shows.any? ? "unsure" : "nothing", tmdb_guesses: {"reason" => reason, "shows" => shows}, tmdb_looked_at: looked_at)
  end

  # For somebody who doesn't want it found again
  def remove_tmdb
    drop_tmdb(tmdb_match: "removed", tmdb_id: nil, tmdb_guesses: nil)
  end

  # Drops everything of TMDB's but the id
  def forget_tmdb = drop_tmdb

  # Whether there's anything of TMDB's to show
  def known? = tmdb.present?

  # What somebody typed, or a media server gave, comes first
  def known_details = details.presence || tmdb&.dig("details")

  def known_date = date || self.class.tmdb_date(tmdb&.dig("date"))

  def certificate = tmdb&.dig("certificate")

  def cast = tmdb ? tmdb["cast"] : []

  # Without the ones that TMDB can't have
  def season_numbers = seasons.where.not(number: nil).order(:number).pluck(:number)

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

  private

  def drop_tmdb(**changes)
    transaction do
      retitle(nil)
      update!(tmdb: nil, **changes)
      seasons.each { |season| season.update!(tmdb: nil) }
    end
    tmdb_changed
  end

  def tmdb_changed
    Video.parse_titles(episodes.ids)
    FetchShowPicturesJob.perform_later(id)
  end

  # Swaps the title that the files give it for TMDB's, or with nil, goes back to it. One
  # that somebody typed, or a media server gave, stays.
  def retitle(wanted)
    own = if former_title
      former_title if title == tmdb&.dig("title")
    elsif title_from_files?
      title
    end
    return unless own

    self.title = wanted || own
    self.former_title = (own unless title == own)
  end

  def title_from_files?
    episodes.joins(:library).where.not(libraries: {kind: "jellyfin"}).pluck(:path, "libraries.name").any? do |path, library|
      EpisodeName.parse(path, library_name: library)&.show&.fetch(:title) == title
    end
  end

  def tmdb_details(answer)
    rating = answer.dig("content_ratings", "results").to_a.find { |result| result["iso_3166_1"] == COUNTRY }
    {
      title: answer["name"].presence, details: answer["overview"].presence, date: self.class.tmdb_date(answer["first_air_date"]),
      certificate: rating&.dig("rating").presence,
      genres: answer["genres"].to_a.filter_map { |genre| genre["name"].presence },
      creators: answer["created_by"].to_a.filter_map { |person| person["name"].presence },
      cast: answer.dig("aggregate_credits", "cast").to_a.sort_by { |person| person["order"].to_i }.first(CAST)
        .map { |person| {name: person["name"].to_s, role: person["roles"].to_a.first.to_h["character"].to_s, picture: person["profile_path"]} },
      poster: answer["poster_path"].presence, backdrop: answer["backdrop_path"].presence
    }
  end

  # Nil if TMDB doesn't have that season
  def tmdb_season(answer)
    return unless answer.is_a?(Hash) && answer["episodes"]

    {
      title: answer["name"].presence, details: answer["overview"].presence,
      episodes: answer["episodes"].map { |episode|
        {number: episode["episode_number"].to_i, title: episode["name"].presence, details: episode["overview"].presence,
         date: self.class.tmdb_date(episode["air_date"])}
      }
    }
  end
end
