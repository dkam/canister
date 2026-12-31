# Browsing. Libraries hold films and shows. Tags are genres.
class JellyfinApi::ItemsController < JellyfinApi::BaseController
  LATEST = 20

  # GET /jellyfin/UserViews
  # A library of nothing but pictures would open to an empty grid
  def libraries
    holding_videos = MediaFile.where(media_item_id: Video.select(:id)).select(:library_id)
    list presenter.libraries(Library.visible.where(id: holding_videos).order(:name).to_a)
  end

  # GET /jellyfin/Items
  def index
    return list(one_item) if JellyfinApi::Guid.to_ids(query["ids"]).one?

    items = JellyfinApi::ItemQuery.new(query, user: user)
    page = presenter.items(items.page)
    list page, total: (items.limit || items.start.positive?) ? items.total : page.size, start: items.start
  end

  # GET /jellyfin/Items/Latest
  # Without what's been watched, as Jellyfin does. A show appears once, whatever has been
  # added to it. It answers with a bare list.
  def latest
    asked = query.reverse_merge("limit" => LATEST, "isplayed" => "false")
      .merge("sortby" => "DateLastContentAdded", "sortorder" => "Descending")
    asked["includeitemtypes"] = asked["includeitemtypes"].gsub(/\b(episode|season)\b/i, "Series") if asked["includeitemtypes"]
    render json: presenter.items(JellyfinApi::ItemQuery.new(asked, user: user).page)
  end

  # GET /jellyfin/Items/Suggestions
  # Something they haven't seen. Another page would repeat some of the first.
  def suggestions
    return list([]) if start.positive?

    asked = {"includeitemtypes" => query["type"].presence || "Movie,Series", "sortby" => "Random", "isplayed" => "false",
             "limit" => query["limit"].presence || LATEST}
    list presenter.items(JellyfinApi::ItemQuery.new(asked, user: user).page)
  end

  # What Canister doesn't have, for apps that would take a 404 for a failure
  def none
    list []
  end

  # GET /jellyfin/UserItems/Resume
  # What's part-way through. The next episodes of shows are in Shows/NextUp.
  def resume
    found = (continue_watching.films + continue_watching.shows.select(&:started?)).sort_by(&:at).reverse
    list presenter.items(page_of(found).map(&:video)), total: found.size, start: start
  end

  # GET /jellyfin/Items/:id
  def show
    render json: detail(find_item)
  end

  # GET /jellyfin/Items/:id/Similar
  # The films or shows that share the most tags. An episode has the ones like its show.
  def similar
    record = find_item
    record = record.show if record.is_a?(Season) || (record.is_a?(Video) && record.season)
    raise ActiveRecord::RecordNotFound unless record.is_a?(Video) || record.is_a?(Show)

    kind = record.is_a?(Show) ? "series" : "movie"
    like = JellyfinApi::ItemQuery.new({"includeitemtypes" => kind}, user: user).scopes[kind]
    ids = Tagging.where(taggable_type: record.class.polymorphic_name, tag_id: record.taggings.select(:tag_id), taggable_id: like.select(:id))
      .where.not(taggable_id: record.id).group(:taggable_id).order(Arel.sql("COUNT(*) DESC, taggable_id"))
      .limit(query["limit"].presence&.to_i&.clamp(0..) || LATEST).pluck(:taggable_id)
    list presenter.items(JellyfinApi::ItemQuery.load(ids.map { |id| [kind, id] }))
  end

  # GET /jellyfin/Genres
  def genres
    tags = Tag.where(id: tag_ids).where.not(name: [nil, ""])
    list named(tags).map { |tag| presenter.tag(tag) }
  end

  # GET /jellyfin/Persons
  def people
    people = Person.joins(:videos).distinct.where.not(name: [nil, ""]).with_attached_image
    # By any of their names
    people = people.where(id: Person.matching(query["searchterm"]).reorder(nil).select(:id)) if query["searchterm"].present?
    list limited(people).map { |person| presenter.person(person) }
  end

  # GET /jellyfin/Studios
  def studios
    studios = Studio.where(id: Video.where.not(studio_id: nil).select(:studio_id)).where.not(name: [nil, ""])
    list named(studios).map { |studio| presenter.studio(studio) }
  end

  # GET /jellyfin/Items/Filters
  def filters
    years = library_scopes.except("season").values.flat_map do |scope|
      scope.where.not(date: nil).distinct.pluck(:date).map(&:year)
    end
    render json: {Genres: Tag.where(id: tag_ids).order(:name).pluck(:name).compact, Tags: [], OfficialRatings: [], Years: years.uniq.sort}
  end

  private

  # An app that asks for one thing by its id is opening its page
  def one_item
    JellyfinApi::ItemQuery.new(query, user: user).page.map { |record| detail(record) }
  end

  # Looking at a file on somebody's server could keep the page waiting, so that's left
  # until it's played
  def detail(record)
    [record, *record.versions.without(record)].select(&:local?).each(&:learn_tracks) if record.is_a?(Video)
    presenter.detail(record)
  end

  def library_scopes
    JellyfinApi::ItemQuery.new(query.slice("parentid", "includeitemtypes"), user: user).scopes
  end

  def tag_ids
    library_scopes.except("season").map { |kind, scope|
      Tagging.where(taggable_type: JellyfinApi::ItemQuery.model(kind).polymorphic_name, taggable_id: scope.select(:id))
    }.reduce(:or)&.select(:tag_id)
  end

  def named(records)
    name = query["searchterm"].presence
    records = records.where("name LIKE ? ESCAPE '\\'", "%#{Video.sanitize_sql_like(name)}%") if name
    limited(records)
  end

  def limited(records)
    records = records.limit(query["limit"].to_i.clamp(0..)) if query["limit"].present?
    records.order(:name, :id)
  end

  def find_item
    [Video, Show, Season, Person, Library.visible, Tag, Studio].each do |kind|
      record = kind.find_by(id: record_id)
      return record if record
    end
    raise ActiveRecord::RecordNotFound
  end
end
