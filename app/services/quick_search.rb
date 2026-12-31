# Finds the few things of each kind that somebody most likely means, for the search box
# in the header. The pages for each kind have the full lists.
#
# A name that is what was typed comes first, then one that starts with it, then one with
# all of its words. Videos and images are also found by their details and path, and those
# come last.
class QuickSearch
  Group = Struct.new(:kind, :items, :rank)

  LIMITS = {shows: 4, videos: 6, people: 4, tags: 4, studios: 3, images: 3}.freeze
  # Enough to choose the best few from
  CANDIDATES = 50
  LONGEST = 100

  attr_reader :query

  def initialize(query)
    @query = query.to_s.scrub("").squish.first(LONGEST)
    @words = @query.downcase.split
  end

  # The kinds that have something, starting with the one that has the best match
  def groups
    return [] if @words.empty?

    @groups ||= LIMITS.keys.map { |kind| Group.new(kind, *send(kind)) }
      .select { |group| group.items.any? }
      .sort_by.with_index { |group, index| [group.rank, index] }
  end

  private

  def shows
    best(:shows, Show.named(@query).with_attached_poster.order(Arel.sql("LENGTH(shows.title)"), :title)) { |show| [show.title] }
  end

  # A show that's found stands for its episodes
  def videos
    seasons = Season.where(show_id: Show.named(@query).select(:id)).select(:id)
    found = Video.full_search(@query)
    found = found.where(season_id: nil).or(found.where.not(season_id: seasons))
    best_items(:videos, found.includes(:screenshots, season: :show, movie: {poster_attachment: :blob}),
      "media_items.season_id IS NOT NULL", "media_items.kind IS 'extra'")
  end

  def images = best_items(:images, Image.full_search(@query))

  def people
    best(:people, Person.matching(@query).includes(:aliases).with_attached_image) { |person| [person.name, *person.aliases.map(&:name)] }
  end

  def tags = best(:tags, named(Tag)) { |tag| [tag.name] }

  def studios = best(:studios, named(Studio)) { |studio| [studio.name] }

  def named(model)
    column = "#{model.table_name}.name"
    @words.inject(model.all) { |found, word| found.where("#{column} LIKE ? ESCAPE '\\'", "%#{like(word)}%") }
      .order(Arel.sql("LENGTH(#{column})"), :name)
  end

  # The best of a kind there aren't thousands of, and the rank of the first
  def best(kind, scope)
    ranked = scope.limit(CANDIDATES).map { |item| [item, yield(item).map { |name| rank(name) }.min] }
      .sort_by.with_index { |(_, rank), index| [rank, index] }.first(LIMITS[kind])
    [ranked.map(&:first), ranked.dig(0, 1)]
  end

  # The same for videos or images, where any number can match, so the database sorts them
  def best_items(kind, scope, *then_by)
    title = MediaItem::DISPLAY_TITLE_SQL
    # A short title has less in it besides what was typed
    order = [rank_sql, *then_by, "LENGTH(#{title})", "(#{title}) COLLATE NOCASE", "media_items.id"]
    items = scope.order(*order.map { |sql| Arel.sql(sql) })
      .limit(LIMITS[kind]).to_a
    [items, (rank(items.first.display_title) if items.any?)]
  end

  def rank(name)
    name = name.to_s.downcase
    typed = @words.join(" ")
    if name == typed then 0
    elsif name.start_with?(typed) then 1
    elsif @words.all? { |word| " #{name}".include?(" #{word}") } then 2
    else 3
    end
  end

  # The same as rank
  def rank_sql
    title = MediaItem::DISPLAY_TITLE_SQL
    typed = like(@words.join(" "))
    words = @words.map { "(' ' || #{title}) LIKE ? ESCAPE '\\'" }.join(" AND ")
    MediaItem.sanitize_sql([
      "CASE WHEN #{title} LIKE ? ESCAPE '\\' THEN 0 WHEN #{title} LIKE ? ESCAPE '\\' THEN 1 WHEN #{words} THEN 2 ELSE 3 END",
      typed, "#{typed}%", *@words.map { |word| "% #{like(word)}%" }
    ])
  end

  def like(text) = ActiveRecord::Base.sanitize_sql_like(text)
end
