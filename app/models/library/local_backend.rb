class Library::LocalBackend < Library::Backend
  def list_files(extensions:)
    if folder_problem
      Rails.logger.warn("Can't list #{library.name}: #{base_path} is #{folder_problem}")
      return []
    end
    unlisted_folders.each { |folder, reason| Rails.logger.warn("Skipping #{File.join(base_path, folder)}: #{reason}") }

    # Cameras and Windows write .JPG, and Dir.glob has no case-insensitive mode here.
    wanted = extensions.flat_map { |ext| [ext, ext.upcase] }
    # base, because a folder's own name can hold characters that mean something in a pattern
    Dir.glob("**/*.{#{wanted.join(",")}}", base: base_path)
  end

  # Why the library's folder can't be read at all: :missing, :broken_link, :not_folder
  # or :unreadable. Nil if it can.
  def folder_problem
    return (File.symlink?(base_path) ? :broken_link : :missing) unless File.exist?(base_path)
    return :not_folder unless File.directory?(base_path)

    :unreadable unless openable?(base_path)
  end

  # Why a scan finds nothing, as [reason, an example]. Only worth asking when it did,
  # because it looks through the whole folder.
  def nothing_found_reason
    return if folder_problem
    return [:empty] if Dir.empty?(base_path)

    folder, reason = unlisted_folders.first
    return [reason, folder] if folder

    file = Dir.glob("**/*", base: base_path).find { |path| File.file?(absolute_path(path)) }
    file ? [:unsupported, file] : [:empty]
  end

  def status
    folder_problem && !new_clips_folder? ? :unreachable : :available
  end

  def status_label
    return "Available" if status == :available

    folder_problem == :unreadable ? "Can’t open folder" : "Folder not found"
  end

  def file_exists?(relative_path)
    File.exist?(absolute_path(relative_path))
  end

  def file_status(relative_path)
    File.stat(absolute_path(relative_path))
    :present
  rescue Errno::ENOENT, Errno::ENOTDIR
    # A link that's still there may lead to a disk that isn't connected
    return :unknown if File.symlink?(absolute_path(relative_path))

    populated? ? :missing : :unknown
  rescue SystemCallError
    :unknown # it may well be there, in a folder that can't be opened
  end

  def populated?
    Dir.exist?(base_path) && !Dir.empty?(base_path)
  rescue SystemCallError
    false
  end

  # An empty folder is what's left when a disk or network share isn't mounted. Clips are
  # on Canister's own disk, so there it only means that there are none.
  def outage(fresh: false)
    return if library.clips?

    Dir.each_child(base_path) { return nil }
    :empty
  rescue Errno::ENOENT, Errno::ENOTDIR
    :missing
  rescue Errno::EACCES, Errno::EPERM
    :unreadable
  rescue SystemCallError
    :not_answering
  end

  def ffmpeg_input(relative_path)
    absolute_path(relative_path)
  end

  def file_size(relative_path)
    File.size(absolute_path(relative_path))
  rescue Errno::ENOENT
    nil
  end

  def file_version(relative_path)
    File.mtime(absolute_path(relative_path)).to_r.to_s
  rescue SystemCallError
    nil
  end

  def read_range(relative_path, range)
    File.open(absolute_path(relative_path), "rb") do |f|
      if range.is_a?(Range)
        f.seek(range.begin)
        f.read(range.end - range.begin + 1)
      elsif range.is_a?(Integer)
        f.seek(range)
        f.read(64 * 1024)
      else
        f.read
      end
    end
  rescue Errno::ENOENT
    nil
  end

  def stream_range(relative_path, range, &block)
    self.class.stream_file(absolute_path(relative_path), range, &block)
  end

  def self.stream_file(path, range)
    File.open(path, "rb") do |f|
      f.seek(range.begin)
      remaining = range.size
      while remaining > 0 && (chunk = f.read([remaining, 64 * 1024].min))
        remaining -= chunk.bytesize
        yield chunk
      end
    end
  end

  def absolute_path(relative_path)
    File.join(base_path, relative_path)
  end

  def local?
    true
  end

  private

  # /videos is the videos folder in Canister's own, which is where Docker mounts it. The
  # full path of a folder in there works as well.
  def base_path
    path = Pathname.new(library.path.to_s).cleanpath
    return path if path.to_s.start_with?("#{Rails.root}/")

    Rails.root.join(path.to_s.delete_prefix("/"))
  end

  # Folders that a listing leaves out, and why. It doesn't follow links to folders,
  # because they can lead round in circles.
  def unlisted_folders
    Dir.glob("**/*/", base: base_path).filter_map do |folder|
      path = absolute_path(folder.chomp("/"))
      if File.symlink?(path)
        [folder.chomp("/"), :linked]
      elsif !openable?(path)
        [folder.chomp("/"), :unreadable]
      end
    end
  end

  def openable?(folder)
    File.readable?(folder) && File.executable?(folder)
  end

  # It's made when the first clip is
  def new_clips_folder?
    library.clips? && folder_problem == :missing
  end
end
