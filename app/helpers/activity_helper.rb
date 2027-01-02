module ActivityHelper
  # "Dan · Streamyfin on Dan's iPhone"
  def transfer_viewer(transfer)
    [transfer.user&.label || "Someone with a shared link", transfer.client].join(" · ")
  end

  def transfer_progress(transfer)
    case transfer.state
    when :finished then "All #{format_filesize(transfer.size)} sent"
    when :cut_off then transfer.percent ? "Cut off at #{transfer.percent}%" : "Cut off"
    when :stalled then ["Download stalled", sent_so_far(transfer), "nothing sent for #{time_ago_in_words(transfer.active_at, include_seconds: true)}"].compact.join(" · ")
    when :ended then "Started downloading straight from the bucket, so there’s no telling whether it finished"
    else transfer.download? ? download_progress(transfer) : stream_progress(transfer)
    end
  end

  private

  def download_progress(transfer)
    if (seconds = transfer.seconds_left)
      left = (seconds < 60) ? "less than a minute left" : "#{distance_of_time_in_words(seconds).sub(/\A(?!about|over|almost)/, "about ")} left"
    end
    return "Downloading straight from the bucket, so not measured" if transfer.via_bucket?

    ["Downloading", sent_so_far(transfer), speed(transfer), left].compact.join(" · ")
  end

  def stream_progress(transfer)
    watch = transfer.watch
    place = "at #{format_duration(watch.position)}#{" of #{format_duration(watch.video.duration)}" if watch.video.duration}" if watch
    how = {"conversion" => "converting as it plays", "bucket" => "straight from the bucket, so not measured"}[transfer.via]
    sent = "#{format_filesize(transfer.bytes_sent)} sent" unless transfer.via_bucket?
    [watch ? "Playing" : "Streaming", place, how, sent, speed(transfer)].compact.join(" · ")
  end

  def sent_so_far(transfer)
    return "#{format_filesize(transfer.position)} so far, converting to a smaller copy" if transfer.via_conversion? && transfer.position
    "#{format_filesize(transfer.position)} of #{format_filesize(transfer.size)} (#{transfer.percent}%)" if transfer.percent
  end

  def speed(transfer) = transfer.current_rate && "#{format_filesize(transfer.current_rate)}/s"
end
