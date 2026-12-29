# Turns a marked stretch of a video into a video of its own, with its own file, so
# it can be downloaded and sent to someone. The files are kept apart from yours, in
# a library that Canister makes for them.
class MarkerPromoter
  LIBRARY_PATH = "storage/clips"

  def self.library
    Library.find_or_create_by!(path: LIBRARY_PATH) { |library| library.assign_attributes(name: "Clips", kind: "local") }
  end

  def initialize(marker)
    @marker = marker
  end

  def promote
    return if @marker.promoted_video

    library = self.class.library
    path = "#{[@marker.label.parameterize.first(60).presence, @marker.id].compact.join("-")}.mp4"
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

    file = video.absolute_path if video.library&.path == LIBRARY_PATH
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

  def save_video(library, path, file)
    require "open_subtitles_hash"

    Video.transaction do
      video = Video.new(title: @marker.label, path: path, library: library, tags: @marker.tags, people: @marker.people)
      video.checksums.build(checksum_type: :opensubtitles, hash_value: OpenSubtitlesHash.compute_hash(file).downcase)
      video.probe!
      @marker.update_columns(promoted_video_id: video.id, promotion: nil)
      video
    end
  end
end
