module SearchesHelper
  # What tells a video in the search box from others with a title like it
  def found_video_summary(video)
    if video.season
      [video.show.title, video.episode_label].compact.join(" · ")
    else
      [(video.kind_name unless video.kind_other?), video.release_date&.year, format_duration(video.duration).presence].compact.join(" · ")
    end
  end
end
