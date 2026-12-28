module MediaSorting
  private

  # Sorts any MediaItem scope by the sort and direction params. The id breaks ties,
  # so items that share a rating or a date don't move between pages.
  def apply_sort(scope)
    sort = params[:sort].presence || "created_at"
    direction = params[:direction] == "asc" ? "asc" : "desc"

    case sort
    when "random"
      scope.reorder(Arel.sql("RANDOM()"))
    when "size"
      scope.reorder(Arel.sql("CAST(media_items.size AS INTEGER) #{direction}, media_items.id #{direction}"))
    when *%w[created_at title date rating duration path]
      scope.reorder("media_items.#{sort} #{direction}, media_items.id #{direction}")
    else
      scope.reorder("media_items.created_at #{direction}, media_items.id #{direction}")
    end
  end
end
