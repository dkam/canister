require "open3"
require "open_subtitles_hash"

# Copies a file into a local library, for a FileCopy. It can be stopped at any moment,
# and carries on from there next time.
#
# The bytes go to a hidden file next to where the finished one will be. Scans skip it, and
# it only gets its real name once it's complete and has been compared with the source.
class FileCopier
  # Asked for in one request, so a server is never sending the whole film at once
  RANGE_SIZE = 64.megabytes
  # Seconds between flushes to the disk, which is also the most that a crash can lose
  SAVE_EVERY = 3
  # Canister's own database is often on the same disk
  SPACE_TO_LEAVE = 500.megabytes

  # Another process has the copy now, or it was cancelled
  Superseded = Class.new(StandardError)

  class Stopped < StandardError
    attr_reader :problem, :retrying

    def initialize(problem, retrying: false)
      @problem = problem
      @retrying = retrying
      super(problem.to_s)
    end
  end

  def initialize(copy)
    @copy = copy
  end

  def call
    return unless @copy.claim

    @copy.broadcast
    check_destination
    if File.exist?(@copy.final_path)
      # Either it was there already, or a crash came between publishing and recording it
      raise Stopped, :name_taken unless same_as_source?(@copy.path)
    else
      choose_source
      download
      verify
      publish
    end
    record
  rescue Superseded
    # If it was cancelled, that may have been before the partial file was opened
    FileUtils.rm_f(@copy.partial_path) unless FileCopy.exists?(@copy.id)
  rescue Stopped => stopped
    Rails.logger.warn("Copying #{@copy.path} to #{@copy.library.name} stopped: #{stopped.problem} #{stopped.cause&.class}")
    @copy.stop(stopped.problem, retrying: stopped.retrying)
  rescue SystemCallError => error
    Rails.logger.warn("Copying #{@copy.path} to #{@copy.library.name} failed: #{error.message}")
    @copy.stop(problem_with_disk(error))
  rescue
    @copy.stop(:unreadable)
    raise
  end

  private

  def source = @copy.source_file

  # An unmounted disk leaves an empty folder, or none. Writing there would fill the disk
  # that Canister itself is on.
  def check_destination
    library = @copy.library
    raise Stopped, :unwritable unless library.takes_copies? && Dir.exist?(library.backend.absolute_path(""))
    raise Stopped, :unwritable unless library.backend.populated? || library.media_files.none?
  end

  def choose_source
    @copy.update!(source_file: FileCopy.source_for(@copy.media_item), bytes_copied: 0) unless source
    raise Stopped, :source_gone unless source
    raise Stopped, :not_allowed unless source.backend.copyable?

    size, version = source_size, source.backend.file_version(source.path)
    # A different file now, so what has been copied is no use
    @copy.bytes_copied = 0 if @copy.size != size || changed?(version)
    @copy.update!(size: size, source_version: version || @copy.source_version)
  end

  def source_size
    size = source.backend.file_size(source.path)
    return size if size&.positive?

    source.status == :missing ? raise(Stopped, :source_gone) : raise(Stopped.new(:unreadable, retrying: true))
  end

  # A version that can't be read says nothing
  def changed?(version)
    version && @copy.source_version && version != @copy.source_version
  end

  def download
    FileUtils.mkdir_p(File.dirname(@copy.partial_path))
    File.open(@copy.partial_path, File::RDWR | File::CREAT) do |file|
      file.binmode
      @file = file
      # Bytes past the saved place may not have reached the disk before a crash
      @position = [file.size, @copy.bytes_copied].min
      file.truncate(@position)
      file.seek(@position)
      save

      while @position < @copy.size
        check_space
        fetch(@position..[@position + RANGE_SIZE, @copy.size].min - 1)
      end
      save
    end
  end

  def fetch(range)
    source.backend.stream_range(source.path, range) do |chunk|
      raise IOError, "more than was asked for" if @position + chunk.bytesize > range.end + 1

      write(chunk)
    end
    # Net::HTTP doesn't mind a response that ends early
    raise IOError, "the connection was cut" unless @position == range.end + 1
  rescue Superseded, Stopped
    raise
  rescue => error
    Rails.logger.warn("Copying #{@copy.path} was interrupted at #{@position}: #{error.class}")
    save
    raise Stopped.new(:unreadable, retrying: true)
  end

  def write(chunk)
    @file.write(chunk)
    @position += chunk.bytesize
    save if now - @saved_at >= SAVE_EVERY
  rescue SystemCallError => error
    raise Stopped, problem_with_disk(error)
  end

  def save
    @file.flush
    @file.fsync
    @saved_at = now
    raise Superseded unless @copy.reached(@position)
  end

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Other copies may be filling the same disk, so this is checked along the way
  def check_space
    free = free_space
    raise Stopped, :no_space if free && free < @copy.size - @position + SPACE_TO_LEAVE
  end

  # Nil if df can't say. The disk filling up is still noticed then.
  def free_space
    output, status = Open3.capture2("df", "-Pk", File.dirname(@copy.partial_path))
    output.lines.last[/\s\d+\s+\d+\s+(\d+)\s+\S+\s+\//, 1]&.to_i&.kilobytes if status.success?
  end

  def verify
    version = source.backend.file_version(source.path)
    start_over(:changed) if source_size != @copy.size || changed?(version)
    start_over(:mismatch) unless same_as_source?(relative_partial_path)
  end

  def start_over(problem)
    File.truncate(@copy.partial_path, 0)
    raise Superseded unless @copy.reached(0)
    raise Stopped, problem
  end

  # Compared as a scan would, by samples from the whole file. Read afresh, because the
  # source may have changed since it was last scanned.
  def same_as_source?(path)
    file = source || FileCopy.source_for(@copy.media_item)
    raise Stopped, :source_gone unless file

    theirs = begin
      FileSampler.new(file.backend, file.path).fingerprint
    rescue FileSampler::Unreadable, SystemCallError
      raise Stopped.new(:unreadable, retrying: true)
    end
    @fingerprint = FileSampler.new(@copy.library.backend, path).fingerprint
    @fingerprint == theirs
  rescue FileSampler::Unreadable # an empty file has the name
    false
  end

  def relative_partial_path
    File.join(File.dirname(@copy.path), File.basename(@copy.partial_path))
  end

  # Neither way can replace a file that somebody put there in the meantime
  def publish
    raise Superseded unless @copy.held?

    File.link(@copy.partial_path, @copy.final_path)
  rescue Errno::EEXIST
    raise Stopped, :name_taken
  rescue Errno::EPERM, Errno::EOPNOTSUPP, Errno::ENOSYS, Errno::EACCES, Errno::EINVAL
    # Some disks and network shares have no hard links
    begin
      File.open(@copy.final_path, File::WRONLY | File::CREAT | File::EXCL) {}
    rescue Errno::EEXIST
      raise Stopped, :name_taken
    end
    begin
      File.rename(@copy.partial_path, @copy.final_path)
    rescue SystemCallError
      File.delete(@copy.final_path)
      raise
    end
  end

  def record
    hash = OpenSubtitlesHash.compute_hash(@copy.final_path).downcase

    FileCopy.transaction do
      # A scan may have found it first
      file = MediaFile.find_or_create_by!(library: @copy.library, path: @copy.path) { |new_file| new_file.media_item = @copy.media_item }
      file.update!(size: File.size(@copy.final_path))
      file.record_checksum(:opensubtitles, hash)
      file.record_checksum(FileSampler::TYPE, @fingerprint)
      @copy.destroy! # and with it the partial file's name
    end
    @copy.broadcast_done
  end

  def problem_with_disk(error)
    case error
    when Errno::ENOSPC, Errno::EDQUOT then :no_space
    else :unwritable
    end
  end
end
