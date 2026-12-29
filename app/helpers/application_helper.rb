module ApplicationHelper
  # Pass more than one section for a link that leads to several of them
  def nav_link_class(*sections)
    active = sections.any? { |section| request.path.start_with?("/#{section}") } || (sections.include?("media") && request.path == root_path)
    base = "text-sm font-medium transition-colors"
    active ? "#{base} text-indigo-600" : "#{base} text-gray-600 hover:text-gray-900"
  end

  def video_sort_options
    media_sort_options.insert(4, ["Duration", "duration"])
  end

  def media_sort_options
    [["Date Added", "created_at"], ["Title", "title"], ["Published Date", "date"], ["Rating", "rating"], ["File Size", "size"], ["Random", "random"], ["Path", "path"]]
  end

  # Where to load a stored picture from. The address never changes, so browsers can
  # keep it. Rails' usual one redirects to a new address each time, and Safari then
  # shows a broken picture whenever it checks a copy it already has.
  def picture_path(attachment)
    rails_storage_proxy_path(attachment)
  end

  # What to save a video as. Browsers replace characters that aren't allowed.
  def download_name(video)
    "#{video.display_title}#{File.extname(video.path)}"
  end

  def rating_stars(rating)
    return "" unless rating
    full = (rating.to_f / 20).round
    full = full.clamp(0, 5)
    safe_join((1..5).map { |i|
      content_tag(:span, "★", class: i <= full ? "text-amber-400" : "text-gray-300")
    })
  end

  def format_duration(seconds)
    return "" unless seconds
    total = seconds.to_i
    h = total / 3600
    m = (total % 3600) / 60
    s = total % 60
    h > 0 ? format("%d:%02d:%02d", h, m, s) : format("%d:%02d", m, s)
  end

  # Where the player can get a video from, best first
  def stream_endpoints(video)
    url_for_kind = {
      direct: stream_video_path(video),
      hls: stream_hls_video_path(video),
      progressive: stream_mp4_video_path(video)
    }

    video.available_streams.map do |s|
      s.except(:kind).merge(
        url: url_for_kind.fetch(s[:kind]),
        seek_mode: s[:seek_mode].to_s,
        video_copy: s[:video_copy],
        audio_transcode: s[:audio_transcode]
      )
    end
  end

  # Marker descriptors for the player timeline overlay.
  def markers_json(markers)
    markers.map { |m|
      {
        id: m.id,
        seconds: m.seconds.to_f,
        end_seconds: m.end_seconds&.to_f,
        title: m.label,
        color: marker_color(m)
      }
    }.to_json
  end

  # Coloured by the first of its tags, so a tag always renders the same hue.
  def marker_color(marker)
    name = marker.tags.map(&:name).min
    return "hsl(0, 0%, 75%)" unless name

    hue = Zlib.crc32(name) % 360
    "hsl(#{hue}, 65%, 55%)"
  end

  # Counts surfaced in the nav queue badge. `pending` covers anything not yet
  # finished (ready to run + scheduled for the future + blocked on a concurrency
  # group); `running` is jobs a worker has claimed.
  def queue_counts
    {
      pending: SolidQueue::ReadyExecution.count + SolidQueue::ScheduledExecution.count + SolidQueue::BlockedExecution.count,
      running: SolidQueue::ClaimedExecution.count,
      failed: SolidQueue::FailedExecution.count
    }
  end

  def format_filesize(size)
    return "" unless size
    bytes = size.to_i
    if bytes >= 1_073_741_824
      format("%.1f GB", bytes.to_f / 1_073_741_824)
    elsif bytes >= 1_048_576
      format("%.1f MB", bytes.to_f / 1_048_576)
    else
      format("%.1f KB", bytes.to_f / 1_024)
    end
  end
end
