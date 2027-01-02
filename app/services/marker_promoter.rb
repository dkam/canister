# Turns a marked stretch of a video into a video of its own, with its own file, so
# it can be downloaded and sent to someone. Each library says where its clips go.
class MarkerPromoter
  def initialize(marker)
    @marker = marker
  end

  def promote
    return if @marker.promoted_video

    library = @marker.video.library&.clips_destination || Library.clips
    path = library.clip_path("#{[@marker.label.parameterize.first(60).presence, @marker.id].compact.join("-")}.mp4")
    file = library.backend.absolute_path(path)
    FileUtils.mkdir_p(File.dirname(file))

    # A scan of the library skips the unfinished file, because of its extension
    unfinished = "#{file}.part"
    cut(unfinished)
    File.rename(unfinished, file)

    video = save_video(library, path, file)
    ScanService.generate_pictures(video)
    video
  rescue
    FileUtils.rm_f([unfinished, file].compact) unless video
    raise
  end

  # Deletes the video and its file. The marker stays, so it can be made again.
  def demote
    video = @marker.promoted_video
    return unless video

    file = video.library.backend.absolute_path(video.path) if video.made_from_marker? && video.library&.takes_clips?
    video.destroy!
    FileUtils.rm_f(file) if file
  end

  private

  # Encoded to play anywhere, whatever the film is in. Its title and chapters are
  # left behind, because they'd describe the film.
  def cut(file)
    VideoCutter.cut(@marker.video, to: file, from: @marker.seconds.to_f, length: (@marker.end_seconds - @marker.seconds).to_f,
      options: ["-map", "0:a:0?", *VideoEncoder.video_opts(copy: false), "-c:a", "aac", "-b:a", "160k", "-ac", "2",
        "-map_metadata", "-1", "-map_chapters", "-1"])
  end

  # The frame picked for the marker, if it's in the clip
  def picture_seconds
    at = @marker.picture_seconds
    at - @marker.seconds.to_f if at&.between?(@marker.seconds, @marker.end_seconds)
  end

  def save_video(library, path, file)
    require "open_subtitles_hash"

    Video.transaction do
      # A scan may have found the file first
      video = Video.find_or_initialize_by(path: path, library: library)
      # and taken it for a copy of something else, which mustn't become the clip
      library.media_files.find_by(path: path)&.destroy! if video.new_record?
      video.assign_attributes(title: @marker.label, tags: @marker.tags, people: @marker.people, rating: @marker.rating, made_from_marker: true, picture_seconds: picture_seconds)
      video.checksums.find_or_initialize_by(checksum_type: :opensubtitles, hash_value: OpenSubtitlesHash.compute_hash(file).downcase)
      video.probe!
      @marker.update_columns(promoted_video_id: video.id, promotion: nil)
      video
    end
  end
end
