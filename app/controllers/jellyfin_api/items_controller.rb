# Browsing. Libraries hold videos, which the apps see as movies. Tags are genres.
class JellyfinApi::ItemsController < JellyfinApi::BaseController
  LATEST = 20

  # GET /jellyfin/UserViews
  # A library of nothing but pictures would open to an empty grid
  def libraries
    holding_videos = MediaFile.where(media_item_id: Video.select(:id)).select(:library_id)
    libraries = Library.visible.where(id: holding_videos).order(:name)
    list libraries.map { |library| presenter.library(library) }
  end

  # GET /jellyfin/Items
  def index
    videos = JellyfinApi::VideoQuery.new(query, user: user)
    items = presenter.videos(videos.page)
    list items, total: (videos.limit || videos.start.positive?) ? videos.matching.count : items.size, start: videos.start
  end

  # GET /jellyfin/Items/Latest
  # Without what's been watched, as Jellyfin does. It answers with a bare list.
  def latest
    asked = query.reverse_merge("limit" => LATEST, "isplayed" => "false").merge("sortby" => "DateCreated", "sortorder" => "Descending")
    render json: presenter.videos(JellyfinApi::VideoQuery.new(asked, user: user).page)
  end

  # GET /jellyfin/UserItems/Resume
  def resume
    matching = JellyfinApi::VideoQuery.new(query, user: user).matching
    watches = user.watches.to_continue.where(video_id: matching.select(:id))
    total = watches.count
    watches = watches.offset(query["startindex"].to_i.clamp(0..)).limit(query["limit"].presence&.to_i&.clamp(0..) || LATEST)
    list presenter.videos(in_order(watches.pluck(:video_id))), total: total
  end

  # GET /jellyfin/Shows/NextUp
  # The next episodes of series, which Canister doesn't have
  def next_up
    list []
  end

  # GET /jellyfin/Items/:id
  def show
    render json: presenter.detail(find_item)
  end

  # GET /jellyfin/Items/:id/Similar
  # The videos that share the most tags
  def similar
    video = Video.find(record_id)
    others = Tagging.where(taggable_type: "MediaItem", tag_id: video.taggings.select(:tag_id)).where.not(taggable_id: video.id)
    ids = others.where(taggable_id: JellyfinApi::VideoQuery.new({}, user: user).matching.select(:id))
      .group(:taggable_id).order(Arel.sql("COUNT(*) DESC, taggable_id"))
      .limit(query["limit"].presence&.to_i&.clamp(0..) || LATEST).pluck(:taggable_id)
    list presenter.videos(in_order(ids))
  end

  # GET /jellyfin/Genres
  def genres
    tags = Tag.where(id: tag_ids).where.not(name: [nil, ""])
    list named(tags).map { |tag| presenter.tag(tag) }
  end

  # GET /jellyfin/Persons
  def people
    people = Person.joins(:videos).distinct.where.not(name: [nil, ""]).with_attached_image
    list named(people).map { |person| presenter.person(person) }
  end

  # GET /jellyfin/Items/Filters
  def filters
    years = matching_library.where.not(date: nil).distinct.pluck(Arel.sql("CAST(strftime('%Y', media_items.date) AS INTEGER)"))
    render json: {Genres: Tag.where(id: tag_ids).order(:name).pluck(:name).compact, Tags: [], OfficialRatings: [], Years: years.sort}
  end

  private

  # in_order_of doesn't know how ids are stored
  def in_order(ids) = Video.where(id: ids).index_by(&:id).values_at(*ids).compact

  def matching_library
    JellyfinApi::VideoQuery.new(query.slice("parentid", "includeitemtypes"), user: user).matching
  end

  def tag_ids
    Tagging.where(taggable_type: "MediaItem", taggable_id: matching_library.select(:id)).select(:tag_id)
  end

  def named(records)
    name = query["searchterm"].presence
    records = records.where("name LIKE ? ESCAPE '\\'", "%#{Video.sanitize_sql_like(name)}%") if name
    records = records.limit(query["limit"].to_i.clamp(0..)) if query["limit"].present?
    records.order(:name, :id)
  end

  def find_item
    [Video, Person, Library.visible, Tag].each do |kind|
      record = kind.find_by(id: record_id)
      return record if record
    end
    raise ActiveRecord::RecordNotFound
  end
end
