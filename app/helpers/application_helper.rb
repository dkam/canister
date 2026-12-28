module ApplicationHelper
  def nav_link_class(section)
    active = request.path.start_with?("/#{section}") || (section == "media" && request.path == root_path)
    base = "text-sm font-medium transition-colors"
    active ? "#{base} text-indigo-600" : "#{base} text-gray-600 hover:text-gray-900"
  end

  def video_sort_options
    media_sort_options.insert(4, ["Duration", "duration"])
  end

  def media_sort_options
    [["Date Added", "created_at"], ["Title", "title"], ["Published Date", "date"], ["Rating", "rating"], ["File Size", "size"], ["Random", "random"], ["Path", "path"]]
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

  # Marker descriptors for the player timeline overlay.
  def markers_json(markers)
    markers.map { |m|
      {
        seconds: m.seconds.to_f,
        end_seconds: m.end_seconds&.to_f,
        title: m.title,
        color: marker_color(m.primary_tag&.name.to_s)
      }
    }.to_json
  end

  # Per-tracklet face boxes for the debug overlay. Coordinates are emitted as
  # fractions of the full video frame (detection ran on a 960px-wide frame),
  # so the client can map them onto the letterboxed player regardless of size.
  def faces_json(video)
    return "[]".html_safe unless video.width.to_i.positive? && video.height.to_i.positive?

    frame_w = 960.0
    frame_h = frame_w * video.height.to_f / video.width.to_f

    video.tracklets.includes(:face_embeddings).map { |t|
      {
        person_id: t.person_id,
        start: (t.start_ms || 0) / 1000.0,
        end: (t.end_ms || 0) / 1000.0,
        boxes: t.face_embeddings.sort_by { |b| b.source_frame_ms.to_i }.map { |b|
          {
            t: b.source_frame_ms.to_i / 1000.0,
            x: b.bbox_x1.to_f / frame_w,
            y: b.bbox_y1.to_f / frame_h,
            w: (b.bbox_x2.to_f - b.bbox_x1.to_f) / frame_w,
            h: (b.bbox_y2.to_f - b.bbox_y1.to_f) / frame_h
          }
        }
      }
    }.to_json
  end

  # Deterministic colour from a tag name, so a tag always renders the same hue.
  def marker_color(name)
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
