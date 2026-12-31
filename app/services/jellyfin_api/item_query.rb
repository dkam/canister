# What an app is asking for, from the parameters of Jellyfin's /Items. The parameters'
# names are expected in lower case.
#
# An answer can mix films, shows, seasons and episodes, which are in three tables. Each
# kind is filtered in its own table, and one query then sorts and pages them together.
class JellyfinApi::ItemQuery
  # Every video that isn't an episode is a movie to the apps, which don't show plain
  # videos in their grids
  KINDS = %w[movie series season episode].freeze

  TITLE = MediaItem::DISPLAY_TITLE_SQL
  WATCHED = "FROM watches WHERE watches.user_id = :user AND watches.video_id"
  EPISODES = "SELECT episodes.id FROM media_items episodes JOIN seasons ON seasons.id = episodes.season_id WHERE seasons.show_id = shows.id"
  VIDEO_SORTS = {
    added: "media_items.created_at", date: MediaItem::DATE_SQL, rating: "media_items.rating", runtime: "media_items.duration",
    played: "(SELECT last_watched_at #{WATCHED} = media_items.id)", plays: "(SELECT play_count #{WATCHED} = media_items.id)"
  }.freeze

  # What each kind has to sort by. Presenter#sort_name says the same as :name, so that
  # the letters down the side of an app's grid match the order.
  COLUMNS = {
    "movie" => {**VIDEO_SORTS, name: TITLE, newest: "media_items.created_at"},
    "episode" => {**VIDEO_SORTS, newest: "media_items.created_at",
      name: "(SELECT PRINTF('%04d - %04d - ', COALESCE(seasons.number, 9999), COALESCE(media_items.episode_number, 9999)) FROM seasons WHERE seasons.id = media_items.season_id) || #{TITLE}"},
    "series" => {
      name: "shows.title", added: "shows.created_at", date: Show::DATE_SQL, rating: "shows.rating",
      newest: "(SELECT MAX(media_items.created_at) FROM media_items JOIN seasons ON seasons.id = media_items.season_id WHERE seasons.show_id = shows.id)",
      played: "(SELECT MAX(last_watched_at) #{WATCHED} IN (#{EPISODES}))", plays: "(SELECT MAX(play_count) #{WATCHED} IN (#{EPISODES}))"
    },
    "season" => {name: "PRINTF('%04d', COALESCE(seasons.number, 9999))", added: "seasons.created_at"}
  }.freeze

  SORTS = {
    "sortname" => :name, "name" => :name, "datecreated" => :added, "datelastcontentadded" => :newest,
    "premieredate" => :date, "productionyear" => :date, "communityrating" => :rating, "runtime" => :runtime,
    "dateplayed" => :played, "seriesdateplayed" => :played, "playcount" => :plays, "isfolder" => :folder, "random" => :random
  }.freeze

  # A video that this user hasn't finished, or an episode they haven't in any version
  FINISHED = "(SELECT video_id FROM watches WHERE user_id = :user AND play_count > 0)"
  UNSEEN = <<~SQL.squish
    media_items.id NOT IN #{FINISHED} AND NOT EXISTS (SELECT 1 FROM media_items version
      WHERE version.season_id = media_items.season_id AND version.episode_number = media_items.episode_number
      AND version.id IN #{FINISHED})
  SQL

  # Videos that anyone can see. A library that's being deleted is already gone.
  def self.visible_videos
    Video.where(library_id: nil).or(Video.where(library_id: Library.visible.select(:id)))
  end

  # Films and whatever else isn't an episode. Extras would be among the films, so they're
  # only there for an app that has their id.
  def self.films(videos) = videos.where(season_id: nil).where("media_items.kind IS NOT 'extra'")

  def initialize(params, user:)
    @params = params
    @user = user
  end

  # A page of records, whatever they are
  def page
    selects = scopes.map { |kind, scope| scope.reorder(nil).select(*columns(kind)).to_sql }
    return [] if selects.empty?

    found = MediaItem.unscoped.from("(#{selects.join(" UNION ALL ")}) AS found").order(*order)
    found = found.offset(start) if start.positive?
    found = found.limit(limit) if limit
    # Rails can't tell that the second is an id
    id = MediaItem.type_for_attribute(:id)
    self.class.load(found.pluck(Arel.sql("found.kind"), Arel.sql("found.id")).map { |kind, value| [kind, id.deserialize(value)] })
  end

  def total = scopes.values.sum(&:count)

  def start = @params["startindex"].to_i.clamp(0..)

  def limit = @params["limit"].presence&.to_i&.clamp(0..)

  # What matches, by kind and before sorting. Kinds that weren't asked for are missing.
  def scopes
    @scopes ||= kinds.index_with { |kind| filter(kind, everything(kind)) }
  end

  # The videos in the library, show or season that was asked about
  def videos
    @videos ||= case parent
    when nil then self.class.visible_videos
    when Library then parent.videos
    when Show then self.class.visible_videos.where(season_id: parent.seasons.select(:id))
    when Season then self.class.visible_videos.where(season_id: parent.id)
    else Video.none
    end
  end

  # The records for pairs of a kind and an id, in the same order
  def self.load(found)
    records = found.group_by(&:first).flat_map do |kind, pairs|
      model(kind).where(id: pairs.map(&:last)).to_a
    end
    by_id = records.index_by(&:id)
    found.filter_map { |_, id| by_id[id] }
  end

  def self.model(kind) = {"series" => Show, "season" => Season}.fetch(kind, Video)

  private

  # :none if there's no such thing
  def parent
    return if @params["parentid"].blank?

    @parent ||= begin
      id = JellyfinApi::Guid.to_id(@params["parentid"])
      Library.visible.find_by(id: id) || Show.find_by(id: id) || Season.find_by(id: id) || :none
    end
  end

  def kinds
    inside = case parent
    when nil, Library then KINDS
    when Show then %w[season episode]
    when Season then %w[episode]
    else []
    end
    asked = list("includeitemtypes")
    inside &= asked.any? ? asked : default_kinds(inside)
    inside - list("excludeitemtypes")
  end

  # Without a type, it's whatever is directly inside
  def default_kinds(inside)
    return inside if @params["ids"].present?

    if @params["recursive"].to_s.casecmp?("true")
      # A library with every episode among its films would be hard to browse
      return inside unless inside.include?("movie")
      return list("filters").include?("isnotfolder") ? %w[movie episode] : %w[movie series]
    end

    inside.include?("movie") ? %w[movie series] : inside.first(1)
  end

  def everything(kind)
    case kind
    when "movie" then @params["ids"].present? ? videos.where(season_id: nil) : self.class.films(videos)
    when "episode" then videos.where.not(season_id: nil)
    when "season" then Season.where(id: videos.select(:season_id))
    when "series" then shows_with(videos)
    end
  end

  def shows_with(episodes) = Show.where(id: Season.where(id: episodes.select(:season_id)).select(:show_id))

  def filter(kind, scope)
    scope = scope.where(id: ids("ids")) if @params["ids"].present?
    scope = search(kind, scope) if @params["searchterm"].present?
    scope = tagged(kind, scope, ids("genreids")) if @params["genreids"].present?
    scope = tagged(kind, scope, Tag.where(name: names("genres")).select(:id)) if @params["genres"].present?
    scope = certified(kind, scope) if @params["officialratings"].present?
    scope = by_video(kind, scope) { |videos| videos.filter_people(ids("personids")) } if @params["personids"].present?
    scope = by_video(kind, scope) { |videos| videos.where(studio_id: ids("studioids")) } if @params["studioids"].present?
    scope = in_years(kind, scope) if @params["years"].present?

    name = "(#{COLUMNS[kind][:name]}) COLLATE NOCASE"
    scope = scope.where("#{name} LIKE ? ESCAPE '\\'", "#{Video.sanitize_sql_like(@params["namestartswith"])}%") if @params["namestartswith"].present?
    scope = scope.where("#{name} >= ?", @params["namestartswithorgreater"]) if @params["namestartswithorgreater"].present?
    scope = scope.where("#{name} < ?", @params["namelessthan"]) if @params["namelessthan"].present?

    states = list("filters")
    states << (@params["isplayed"].to_s.casecmp?("true") ? "isplayed" : "isunplayed") if @params["isplayed"].present?
    states.inject(scope) { |found, state| in_state(kind, found, state) }
  end

  # Finding a show is enough, without each of its episodes as well
  def search(kind, scope)
    words = @params["searchterm"]
    case kind
    when "series" then scope.merge(Show.named(words))
    when "season" then scope.none
    when "movie" then scope.full_search(words)
    when "episode"
      scope = scope.where.not(season_id: Season.where(show_id: Show.named(words).select(:id)).select(:id)) if kinds.include?("series")
      scope.full_search(words)
    end
  end

  def tagged(kind, scope, tags)
    return scope.none if kind == "season"

    type = (kind == "series") ? "Show" : "MediaItem"
    scope.where(id: Tagging.where(taggable_type: type, tag_id: tags).select(:taggable_id))
  end

  # Only films from TMDB have a certificate
  def certified(kind, scope)
    (kind == "movie") ? scope.where(movie_id: Movie.where(certificate: names("officialratings")).select(:id)) : scope.none
  end

  def in_years(kind, scope)
    return scope.none if kind == "season"

    scope.where("CAST(strftime('%Y', #{COLUMNS[kind][:date]}) AS INTEGER) IN (?)", list("years").map(&:to_i))
  end

  # A show or a season matches if one of its episodes does
  def by_video(kind, scope)
    case kind
    when "series" then scope.merge(shows_with(yield(videos)))
    when "season" then scope.where(id: yield(videos).select(:season_id))
    else yield(scope)
    end
  end

  # A show is played once nothing in it is unseen
  def in_state(kind, scope, state)
    folder = %w[series season].include?(kind)
    case state
    when "isunplayed" then by_video(kind, scope) { |videos| videos.where(UNSEEN, user: user_id) }
    when "isplayed" then scope.where.not(id: in_state(kind, scope, "isunplayed").select(:id))
    when "isresumable" then by_video(kind, scope) { |videos| videos.where(id: @user.watches.in_progress.select(:video_id)) }
    when "isfolder" then folder ? scope : scope.none
    when "isnotfolder" then folder ? scope.none : scope
    # Canister has no favourites
    when "isfavorite", "isfavoriteorlikes", "likes" then scope.none
    else scope
    end
  end

  # Named, because each kind has to give the same columns in the same order
  def columns(kind)
    table = self.class.model(kind).table_name
    values = sorts.each_with_index.map do |sort, i|
      value = case sort
      when :folder then %w[series season].include?(kind) ? 1 : 0
      when :random then "RANDOM()"
      else COLUMNS[kind][sort] || "NULL"
      end
      Arel.sql("#{value} AS sort_#{i}", user: user_id)
    end
    [Arel.sql("'#{kind}' AS kind"), Arel.sql("#{table}.id AS id"), *values]
  end

  def sorts = @sorts ||= list("sortby").filter_map { |name| SORTS[name] }.presence || [:name]

  # Each sort can have its own direction. The last one given goes for the rest.
  def order
    directions = list("sortorder").map { |direction| direction.start_with?("desc") ? "DESC" : "ASC" }
    last = directions.last || "ASC"
    sorted = sorts.each_with_index.map do |sort, i|
      Arel.sql("found.sort_#{i}#{" COLLATE NOCASE" if sort == :name} #{directions[i] || last}")
    end
    # So that ties don't move between pages
    sorted << Arel.sql("found.id #{last}")
  end

  # Raw SQL needs the id as the database holds it
  def user_id = User.type_for_attribute(:id).serialize(@user.id)

  def list(name) = @params[name].to_s.downcase.split(/[,|]/).map(&:strip).compact_blank

  # As they were typed, commas and all
  def names(name) = @params[name].to_s.split("|").compact_blank

  def ids(name) = JellyfinApi::Guid.to_ids(@params[name])
end
