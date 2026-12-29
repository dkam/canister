# The videos an app is asking for, from the parameters of Jellyfin's /Items. The
# parameters' names are expected in lower case.
class JellyfinApi::VideoQuery
  # Every video is a movie to the apps, which don't show plain videos in their grids
  TYPE = "Movie"

  # What a video is called, as Video#full_title has it, so that the letters down
  # the side of an app's grid match the order of the titles
  FILENAME = "REPLACE(media_items.path, RTRIM(media_items.path, REPLACE(media_items.path, '/', '')), '')"
  SHOW = <<~SQL.squish
    (SELECT shows.title || ' - ' || CASE WHEN seasons.number IS NULL OR media_items.episode_number IS NULL THEN ''
      ELSE PRINTF('S%02dE%02d - ', seasons.number, media_items.episode_number) END
      FROM seasons JOIN shows ON shows.id = seasons.show_id WHERE seasons.id = media_items.season_id)
  SQL
  NAME = "(COALESCE(#{SHOW}, '') || COALESCE(NULLIF(media_items.title, ''), #{FILENAME})) COLLATE NOCASE"

  SORTS = {
    "sortname" => NAME,
    "name" => NAME,
    "datecreated" => "media_items.created_at",
    "datelastcontentadded" => "media_items.created_at",
    "premieredate" => "media_items.date",
    "productionyear" => "media_items.date",
    "communityrating" => "media_items.rating",
    "runtime" => "media_items.duration",
    "dateplayed" => "(SELECT last_watched_at FROM watches WHERE watches.video_id = media_items.id AND watches.user_id = :user)",
    "playcount" => "(SELECT play_count FROM watches WHERE watches.video_id = media_items.id AND watches.user_id = :user)",
    "random" => "RANDOM()"
  }.freeze

  def initialize(params, user:)
    @params = params
    @user = user
  end

  # Before sorting and paging, for counting
  def matching
    @matching ||= filters.inject(in_libraries) { |videos, filter| filter.call(videos) }
  end

  def page
    videos = matching.reorder(*order)
    videos = videos.offset(start) if start.positive?
    limit ? videos.limit(limit) : videos
  end

  def start = @params["startindex"].to_i.clamp(0..)

  def limit = @params["limit"].presence&.to_i&.clamp(0..)

  private

  # A library that's being deleted is already gone as far as anyone can see
  def in_libraries
    videos = Video.where(library_id: nil).or(Video.where(library_id: Library.visible.select(:id)))
    return videos if @params["parentid"].blank?

    library = Library.visible.find_by(id: JellyfinApi::Guid.to_id(@params["parentid"]))
    library ? library.videos : Video.none
  end

  def filters
    [].tap do |filters|
      add = ->(&filter) { filters << filter }
      wanted_types = list("includeitemtypes")
      add.call { |videos| videos.none } if wanted_types.any? && wanted_types.exclude?(TYPE.downcase)
      add.call { |videos| videos.none } if list("excludeitemtypes").include?(TYPE.downcase)

      add.call { |videos| videos.where(id: ids("ids")) } if @params["ids"].present?
      add.call { |videos| videos.full_search(@params["searchterm"]) } if @params["searchterm"].present?
      add.call { |videos| videos.where(id: tagged(ids("genreids"))) } if @params["genreids"].present?
      add.call { |videos| videos.filter_people(ids("personids")) } if @params["personids"].present?
      add.call { |videos| videos.where(studio_id: ids("studioids")) } if @params["studioids"].present?
      add.call { |videos| videos.where("CAST(strftime('%Y', media_items.date) AS INTEGER) IN (?)", list("years").map(&:to_i)) } if @params["years"].present?
      add.call { |videos| videos.where("#{NAME} LIKE ? ESCAPE '\\'", "#{Video.sanitize_sql_like(@params["namestartswith"])}%") } if @params["namestartswith"].present?
      add.call { |videos| videos.where("#{NAME} < ?", @params["namelessthan"]) } if @params["namelessthan"].present?

      list("filters").each { |name| add.call { |videos| in_state(videos, name) } }
      add.call { |videos| in_state(videos, played? ? "isplayed" : "isunplayed") } if @params["isplayed"].present?
    end
  end

  def played? = @params["isplayed"].casecmp?("true")

  def in_state(videos, name)
    case name
    when "isplayed" then videos.where(id: finished)
    when "isunplayed" then videos.where.not(id: finished)
    when "isresumable" then videos.where(id: @user.watches.to_continue.reorder(nil).select(:video_id))
    # Canister has no favourites, or folders of videos
    when "isfavorite", "isfavoriteorlikes", "likes", "isfolder" then videos.none
    else videos
    end
  end

  def finished = @user.watches.finished.select(:video_id)

  def tagged(tag_ids)
    Tagging.where(taggable_type: "MediaItem", tag_id: tag_ids).select(:taggable_id)
  end

  # Each sort can have its own direction. The last one given goes for the rest.
  def order
    directions = list("sortorder").map { |direction| direction.start_with?("desc") ? "DESC" : "ASC" }
    sorts = list("sortby").each_with_index.filter_map do |name, i|
      column = SORTS[name] or next
      Arel.sql("#{column} #{directions[i] || directions.last || "ASC"}", user: user_id)
    end
    sorts = [Arel.sql("#{NAME} ASC")] if sorts.empty?
    # So that ties don't move between pages
    sorts << Arel.sql("media_items.id #{directions.last || "ASC"}")
  end

  # Raw SQL needs the id as the database holds it
  def user_id = User.type_for_attribute(:id).serialize(@user.id)

  def list(name) = @params[name].to_s.downcase.split(/[,|]/).map(&:strip).compact_blank

  def ids(name) = JellyfinApi::Guid.to_ids(@params[name])
end
