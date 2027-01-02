# Works out why a video might not play, from what Canister knows and by asking each
# library whether it still has the file. It doesn't read the file.
class PlaybackCheck
  LOG_LINES = 10

  def initialize(video)
    @video = video
  end

  # In words, the likeliest first. Empty if everything looks right from here.
  def problems
    @problems ||= [no_copy, unreachable, unprobed, no_streams].compact
  end

  # What the player is offered, best first
  def streams
    @streams ||= @video.available_streams.map do |stream|
      converts = [("video" unless stream[:video_copy]), ("audio" if stream[:audio_transcode])].compact
      {name: stream[:label], needs: stream[:play_type], converts: converts.presence&.join(" and ")}.compact
    end
  end

  # Each file, and whether its library still has it: present, missing or unknown
  def copies
    @copies ||= @video.media_files.includes(library: :jellyfin_server).map do |file|
      {library: file.library.name, kind: file.library.kind, path: file.path, size: file.size, file: file.status,
       library_state: file.library.reload.reachability_summary.last, main: @video.main_file?(file)}
    end
  end

  # The end of FFmpeg's log from the last time the video was converted while it played
  def conversion_log
    log = Hls::SegmentCache.dirs_of(@video.id).map { |dir| dir.join("ffmpeg.log") }.select(&:exist?).max_by(&:mtime)
    return unless log

    {at: log.mtime, lines: log.readlines.last(LOG_LINES).join} if log.size?
  rescue SystemCallError
    nil
  end

  private

  def no_copy
    if copies.empty?
      "There's no record of a file for it. A scan of its library would find the file again."
    elsif copies.all? { |copy| copy[:file] == :missing }
      "Its file is gone from #{copies.map { |copy| copy[:library] }.to_sentence}."
    end
  end

  def unreachable
    down = copies.select { |copy| copy[:file] == :unknown }
    return if down.empty?

    "Canister couldn't check the file in #{down.map { |copy| "#{copy[:library]} (#{copy[:library_state]})" }.to_sentence}."
  end

  def unprobed
    missing = {"video codec" => @video.video_codec, "duration" => @video.duration}.select { |_, value| value.blank? }.keys
    return if missing.empty?

    "Its #{missing.to_sentence} #{missing.one? ? "isn't" : "aren't"} known, because the file hasn't been read successfully. \"Probe missing metadata\" on the Jobs page tries again."
  end

  def no_streams
    "The player is offered nothing to play." if streams.empty?
  end
end
