# Moves a video that Canister made from a marker, and its file, to another library.
# Only those: other files are yours, and are never touched.
class ClipMover
  Error = Class.new(StandardError)

  def initialize(video)
    @video = video
  end

  def move_to(library)
    raise Error, "Only videos made from markers can be moved" unless @video.made_from_marker?
    raise Error, "#{library.name} can’t take clips" unless library.takes_clips?
    raise Error, "#{@video.library.name} is read only" unless @video.library.takes_clips?
    return if library == @video.library

    path = library.clip_path(File.basename(@video.path))
    from, to = @video.library.backend.absolute_path(@video.path), library.backend.absolute_path(path)
    raise Error, "The file is missing" unless File.exist?(from)
    raise Error, "#{library.name} already has a file with that name" if File.exist?(to)

    # Copied first and deleted last, so the video always has a file. A scan skips the
    # unfinished copy because of its extension, and records the finished one as
    # another copy of the video.
    unfinished = "#{to}.part"
    FileUtils.mkdir_p(File.dirname(to))
    FileUtils.cp(from, unfinished)
    File.rename(unfinished, to)
    @video.update!(path: path, library: library)
    moved = true
    FileUtils.rm_f(from)
  rescue SystemCallError => error
    raise if moved
    raise Error, "The file couldn’t be copied (#{error.class.name.demodulize})"
  ensure
    FileUtils.rm_f([unfinished, (to if unfinished)].compact) unless moved
  end
end
