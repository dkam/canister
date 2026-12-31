# What a page of cards shows: one for each show, and one for everything else.
#
# Filters like the library narrow down which videos and images there are, and a show
# appears if any of its episodes are left. The others look for something in particular,
# such as a tag or a word. A show that has it appears as itself. Otherwise the episodes
# that have it appear one by one.
#
# A show is paged and sorted as its newest episode (its "stand-in"), so that everything
# is still one query on media_items.
class MediaGrid
  # Filters that shows have too
  SHOW_FILTERS = %w[tags rating untagged].freeze
  # Filters that only fit an episode, so they never find a whole show
  EPISODE_FILTERS = %w[filter_people has_markers].freeze
  # What a show has of its own to sort by
  SHOW_SORTS = %w[title date rating].freeze

  def initialize(model, filters, search: nil)
    @particular, everything = filters.to_h.stringify_keys.partition { |name, _| (SHOW_FILTERS + EPISODE_FILTERS).include?(name) }.map(&:to_h)
    @scope = model.filter(everything)
    @model = model
    @search = search.presence
  end

  # Before sorting and paging
  def items
    return @scope.where(season_id: nil).or(@scope.where(id: stand_ins)) if whole?

    found = apply(@particular, @scope)
    found = found.full_search(@search) if @search
    # An untagged show says all there is to say about its episodes
    found = found.where(season_id: nil) if @particular.key?("untagged")
    found = @model.where(id: found.select(:id))
    @model.where(id: found.where(season_id: nil).or(found.where.not(season_id: seasons)).select(:id)).or(@model.where(id: stand_ins))
  end

  # The columns to sort by, for shows as well. Only SHOW_SORTS need this.
  def sortable(sort)
    return items unless SHOW_SORTS.include?(sort)

    folded = Season.joins(:show).where(show_id: shows.select(:id))
      .select("seasons.id AS season_id, shows.title, #{Show::DATE_SQL} AS date, shows.rating")
    items.joins("LEFT JOIN (#{folded.to_sql}) AS shown ON shown.season_id = media_items.season_id")
  end

  def self.sort_column(sort)
    column = MediaItem.sort_column(sort)
    SHOW_SORTS.include?(sort) ? "CASE WHEN shown.season_id IS NULL THEN #{column} ELSE shown.#{sort} END" : column
  end

  # A page of items with each stand-in replaced by its show
  def cards(page)
    page = page.to_a
    preload(page, season: {show: {poster_attachment: :blob}})
    wanted = shows.where(id: page.filter_map { |item| show_id(item) }).ids.to_set

    page.map { |item| wanted.include?(show_id(item)) ? Card.new(item.season.show, item) : item }.tap do |cards|
      found = cards.grep(Card)
      counts = Show.counts(found.map(&:show))
      found.each { |card| card.seasons, card.episodes = counts[card.show.id] }
      preload(cards.grep(Video), [:studio, :people])
    end
  end

  # A show on the page, with the episode that lends it a picture if it has no poster
  Card = Struct.new(:show, :episode, :seasons, :episodes)

  private

  # As Filterable does it, but to a scope
  def apply(filters, scope)
    filters.inject(scope) { |found, (name, value)| found.public_send(name, value.is_a?(String) ? value.split(",") : value) }
  end

  # Nothing in particular is being looked for, so every show is itself
  def whole? = @particular.empty? && !@search

  def show_id(item) = item.is_a?(Video) ? item.season&.show_id : nil

  def shows
    @shows ||= if @particular.keys.intersect?(EPISODE_FILTERS)
      Show.none
    else
      shows = apply(@particular, Show.all)
      @search ? shows.merge(Show.named(@search)) : shows
    end
  end

  def seasons = Season.where(show_id: shows.select(:id)).select(:id)

  # The newest episode of each show, out of those in scope. SQLite takes the id from
  # the row that has the MAX.
  def stand_ins
    newest = @scope.joins("JOIN seasons ON seasons.id = media_items.season_id")
    newest = newest.where(season_id: seasons) unless whole?
    newest = newest.group("seasons.show_id").select("media_items.id, MAX(media_items.created_at)")
    MediaItem.unscoped.from(newest, :newest).select("newest.id")
  end

  def preload(records, associations)
    records = records.grep(Video)
    ActiveRecord::Associations::Preloader.new(records: records, associations: associations).call if records.any?
  end
end
