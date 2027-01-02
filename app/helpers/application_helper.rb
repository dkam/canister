module ApplicationHelper
  # A link in the top navigation, underlined while its section is showing.
  # Pass more than one section for a link that leads to several of them.
  def nav_link(name, path, *sections, **options)
    active = sections.any? { |section| request.path.start_with?("/#{section}") } || (sections.include?("media") && request.path == root_path)
    # "page" is only for the page the link goes to, and "true" for the ones beneath it
    current = (request.path == path || request.path == root_path) ? "page" : "true" if active

    link_to name, path, aria: {current: current}, class: ["flex items-center border-l-2 px-3 min-h-11 xl:min-h-0 xl:h-full xl:border-l-0 xl:border-b-2 xl:px-0 xl:pt-0.5 text-sm font-medium transition-colors", current_link_class(active)], **options
  end

  # Shared by the top navigation and the settings tabs, so both mark the current page alike
  def current_link_class(current)
    if current
      "border-indigo-600 dark:border-indigo-400 text-indigo-600 dark:text-indigo-400"
    else
      "border-transparent text-gray-600 dark:text-gray-400 hover:text-gray-900 dark:hover:text-gray-100"
    end
  end

  # Carries the seed of a random order along. See Shuffling.
  def next_page_path(pagy)
    pagy.page_url(:next, querify: ->(query) { query["seed"] = @seed if @seed })
  end

  # The pages that show one kind of video
  def video_kind_page(kind)
    {"movie" => ["Movies", movies_path], "tv" => ["TV", tv_path], "music_video" => ["Music videos", music_videos_path], "clip" => ["Clips", clips_path]}
      .fetch(kind, ["Videos", videos_path])
  end

  def video_sort_options
    media_sort_options.insert(4, ["Duration", "duration"])
  end

  def media_sort_options
    [["Date Added", "created_at"], ["Title", "title"], ["Published Date", "date"], ["Rating", "rating"], ["File Size", "size"], ["Random", "random"], ["Path", "path"]]
  end

  # Leaves out what isn't known or isn't there
  def show_summary(show, seasons: 0, episodes: 0)
    [show.known_date&.year, (pluralize(seasons, "season") if seasons.positive?), (pluralize(episodes, "episode") if episodes.positive?)].compact.join(" · ")
  end

  # Where to load a stored picture from. The address never changes, so browsers can
  # keep it. Rails' usual one redirects to a new address each time, and Safari then
  # shows a broken picture whenever it checks a copy it already has.
  def picture_path(attachment)
    rails_storage_proxy_path(attachment)
  end

  # The still that stands for a video. Browsers keep it for a week, so its address
  # changes when the picture does.
  def video_still_path(video)
    screenshot_video_path(video, {v: video.picture_version}.compact)
  end

  # The frame somebody picked, or else the first one of the marker's clip, made when it's
  # first asked for. Nil until there's a clip, because the video's own picture is of
  # another moment.
  def marker_still_path(marker)
    return picture_path(marker.picture) if marker.picture.attached?

    rails_storage_proxy_path(marker.clip.preview({})) if marker.clip.attached?
  end

  # What to save a video as. Browsers replace characters that aren't allowed.
  def download_name(video)
    "#{video.full_title}#{File.extname(video.path)}"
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
  def stream_endpoints(video, audio: nil)
    index = audio&.fetch("index")
    url_for_kind = {
      direct: stream_video_path(video),
      hls: stream_hls_video_path(video, audio: index),
      progressive: stream_mp4_video_path(video, audio: index)
    }

    video.available_streams(audio: audio).map do |s|
      s.except(:kind, :audio_index).merge(
        url: url_for_kind.fetch(s[:kind]),
        seek_mode: s[:seek_mode].to_s,
        video_copy: s[:video_copy],
        audio_transcode: s[:audio_transcode]
      )
    end
  end

  # What the player's audio menu offers, each with its own streams. Empty if there's
  # nothing to choose between.
  def audio_choices(video)
    tracks = video.audio_tracks
    return [] unless tracks.many?

    tracks.each_with_index.map do |track, i|
      {
        label: audio_label(track, i + 1),
        language: track["language"],
        default: track == video.default_audio_track,
        streams: stream_endpoints(video, audio: track)
      }
    end
  end

  # "Spanish · EAC3 5.1"
  def audio_label(track, number)
    language = JellyfinApi.language(track["language"])
    sound = [track["codec"]&.upcase, track["layout"]&.delete_suffix("(side)")].compact_blank.join(" ")
    [language || ("Track #{number}" if track["title"].blank?), track["title"].presence, sound.presence].compact.uniq.join(" · ")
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

  # For the badge in the navigation
  def queue_counts = JobQueue.counts

  def exact_time(time) = time.utc.strftime("%-d %b %Y, %H:%M UTC")

  # "3 days ago", with the exact time on hover
  def time_ago_tag(time) = time_tag(time, "#{time_ago_in_words(time)} ago", title: exact_time(time))

  # When the jobs in a FailedJob::Bucket failed. The first is left out if it would read the same.
  def failure_times(bucket)
    first, last = bucket.first_failed_at, bucket.last_failed_at
    return safe_join(["Failed ", time_ago_tag(last)]) if time_ago_in_words(first) == time_ago_in_words(last)

    safe_join(["Last failed ", time_ago_tag(last), ", first ", time_ago_tag(first)])
  end

  # "about 20 min left", rounded more the longer it is, because it's a guess
  def scan_time_left(scan)
    return unless (seconds = scan.time_left)

    minutes = (seconds / 60.0).ceil
    return "less than a minute left" if minutes <= 1

    step = [[10, 1], [60, 5], [300, 15]].find { |limit, _| minutes <= limit }&.last || 60
    hours, minutes = ((minutes / step.to_f).round * step).divmod(60)
    "about #{[("#{hours} hr" if hours.positive?), ("#{minutes} min" if minutes.positive?)].compact.join(" ")} left"
  end

  # How a library's last scan ended
  def scan_result(scan)
    count = "#{number_with_delimiter(scan.done)} of #{number_with_delimiter(scan.total)} files" if scan.total
    ago = "#{time_ago_in_words(scan.updated_at)} ago"

    if scan.finished? && scan.total.to_i.zero?
      ["Last scanned #{ago}, and found no videos or images.", nothing_found(scan.library)].compact.join(" ")
    elsif scan.finished?
      "Last scanned #{ago}: #{pluralize(number_with_delimiter(scan.total), "file")}."
    elsif scan.stopped?
      "The last scan was stopped #{ago}#{", after #{count}" if count}. Everything it found is kept, and the next scan skips it."
    elsif scan.failed?
      "The last scan failed #{ago}#{", after #{count}" if count}. The Jobs page says why."
    else
      "The last scan was interrupted#{" after #{count}" if count}. Scan again to finish it."
    end
  end

  # Why a library on this server has nothing in it
  def nothing_found(library)
    return unless library.kind_local?

    reason, example = library.backend.nothing_found_reason
    case reason
    when :empty then "The folder is empty."
    when :linked then "“#{example}” is a link to another folder, and scans don’t follow those. Add the folder it leads to as a library."
    when :unreadable then "Canister isn’t allowed to open “#{example}”."
    when :unsupported then "There are files, such as “#{File.basename(example)}”, but none of a type it can use: #{library.scan_extensions.to_sentence}."
    end
  end

  # Why a library's folder can't be read, or nil
  def folder_problem(library)
    return unless library.kind_local? && library.backend.status != :available

    folder = library.backend.absolute_path("").chomp("/")
    case library.backend.folder_problem
    when :missing then "Canister can’t find the folder #{folder}. In Docker, that’s the path inside the container."
    when :broken_link then "#{folder} is a link to #{File.readlink(folder)}, which isn’t there. In Docker, a link has to lead to somewhere inside the container."
    when :not_folder then "#{folder} is a file, not a folder."
    when :unreadable then "Canister isn’t allowed to open the folder #{folder}. Check its permissions."
    end
  end

  # What a library's jobs are waiting for
  def paused_because(library)
    case library.jobs_paused_reason
    when "missing" then "its folder isn’t there"
    when "empty" then "its folder is empty, which is how a disk or network share looks when it isn’t connected"
    when "unreadable" then "Canister isn’t allowed to open its folder"
    when "signed_out" then "its Jellyfin server no longer accepts Canister’s sign-in"
    else library.local? ? "its disk or network share isn’t answering" : "its server isn’t answering"
    end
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
