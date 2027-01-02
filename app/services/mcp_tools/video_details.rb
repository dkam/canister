class McpTools::VideoDetails < McpTools::Base
  tool_name "video_details"
  reads "A video, and why it won't play", "Who is in one video, how it is stored and encoded, what the player is offered, and anything that would stop it playing. Asks each library whether it still has the file, so it can take a few seconds.",
    video: {type: "string", minLength: 1, maxLength: 500, description: "The video's id, or the address of its page in Canister.", required: true}

  ID_IN_ADDRESS = %r{/videos/([0-9a-z]+)}

  def answer(video:)
    video = Video.find_by(id: video[ID_IN_ADDRESS, 1] || video.strip)
    raise McpTools::Error, "There's no video with that id. find_videos can look for it by name." unless video

    check = PlaybackCheck.new(video)
    copies = check.copies
    {
      id: video.id, title: video.full_title, type: video.kind_name, added: video.created_at,
      video_codec: video.video_codec, audio_codec: video.audio_codec,
      audio_tracks: video.tracks && video.audio_tracks.map { |track| track.slice("language", "title", "codec", "layout", "default") }, width: video.width, height: video.height,
      framerate: video.framerate, bitrate: video.bitrate, duration_seconds: video.duration,
      people: people_in(video),
      copies: copies,
      playback: {
        problems: check.problems.presence || "None that can be seen from the server. The browser may not play the stream it was given.",
        offered: check.streams, has_transcode: video.transcoded?, last_conversion: check.conversion_log
      }.compact,
      errors: ErrorReport.where(media_item_id: video.id).order(last_seen_at: :desc).limit(10).map { |error| report(error) }
    }.compact
  end

  private

  def people_in(video)
    video.contributions.includes(:person).group_by(&:person).sort_by { |person, _| person.display_name.downcase }
      .map { |person, contributions| {**name_of(person), contributions: kinds_of(contributions)} }
  end
end
