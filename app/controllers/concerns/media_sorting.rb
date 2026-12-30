module MediaSorting
  private

  # A page of cards. See MediaGrid.
  def grid_page(model, filters, **)
    grid = MediaGrid.new(model, filters, search: params[:q])
    items = apply_sort(grid.sortable(params[:sort]), column: MediaGrid.method(:sort_column))
    pagy, items = pagy(items, **)
    [pagy, grid.cards(items)]
  end

  # Sorts any MediaItem scope by the sort and direction params. The id breaks ties,
  # so items that share a rating or a date don't move between pages.
  def apply_sort(scope, column: MediaItem.method(:sort_column))
    sort = params[:sort].presence || "created_at"
    direction = params[:direction] == "asc" ? "asc" : "desc"

    case sort
    when "random"
      scope.reorder(Arel.sql("RANDOM()"))
    when "size"
      scope.reorder(Arel.sql("CAST(media_items.size AS INTEGER) #{direction}, media_items.id #{direction}"))
    when "title"
      scope.reorder(Arel.sql("(#{column.call(sort)}) COLLATE NOCASE #{direction}, media_items.id #{direction}"))
    when *%w[created_at date rating duration path]
      scope.reorder(Arel.sql("#{column.call(sort)} #{direction}, media_items.id #{direction}"))
    else
      scope.reorder("media_items.created_at #{direction}, media_items.id #{direction}")
    end
  end
end
