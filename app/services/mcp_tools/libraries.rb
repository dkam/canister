class McpTools::Libraries < McpTools::Base
  tool_name "list_libraries"
  reads "Libraries", "Every library: where it is, whether it can be reached, how much is in it, and how its latest scan is going or ended."

  def answer
    counts = MediaFile.joins(:media_item).group(:library_id, "media_items.type").distinct.count(:media_item_id)

    {libraries: Library.includes(:latest_scan, :jellyfin_server).order(:name).map { |library|
      {
        id: library.id, name: library.name, kind: library.kind, location: library.location,
        # From the last time it was checked, which may be a while ago
        state: library.status_deleting? ? "Being deleted" : library.reachability_summary.last,
        state_checked: library.reachability_checked_at,
        read_only: library.read_only?, seek_previews: library.seek_previews,
        videos: counts.fetch([library.id, "Video"], 0), images: counts.fetch([library.id, "Image"], 0),
        jobs_paused: (paused(library) if library.jobs_paused?),
        latest_scan: scan_of(library)
      }.compact
    }}
  end

  private

  def paused(library)
    @waiting ||= JobQueue.paused_by_library
    {since: library.jobs_paused_at, reason: library.jobs_paused_reason, jobs_waiting: @waiting[library.id]}
  end
end
