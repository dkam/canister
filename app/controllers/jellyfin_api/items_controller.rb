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

  # GET /jellyfin/UserItems/Resume
  # What's part-way through. The next episodes of shows are in Shows/NextUp.
  def resume
    found = (continue_watching.films + continue_watching.shows.select(&:started?)).sort_by(&:at).reverse
    page = found.drop(query["startindex"].to_i.clamp(0..))
    page = page.first(query["limit"].to_i.clamp(0..)) if query["limit"].present?
    list presenter.items(page.map(&:video)), total: found.size
  end

  # GET /jellyfin/Items/:id
  def show
    render json: presenter.detail(find_item)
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

  # GET /jellyfin/Items/Filters
  def filters
    years = library_scopes.except("season").values.flat_map do |scope|
      scope.where.not(date: nil).distinct.pluck(:date).map(&:year)
    end
    render json: {Genres: Tag.where(id: tag_ids).order(:name).pluck(:name).compact, Tags: [], OfficialRatings: [], Years: years.uniq.sort}
  end

  private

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
    [Video, Show, Season, Person, Library.visible, Tag].each do |kind|
      record = kind.find_by(id: record_id)
      return record if record
    end
    raise ActiveRecord::RecordNotFound
  end
end
