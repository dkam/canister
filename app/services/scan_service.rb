# Scanning pipeline for importing media files into the database.
#
# An image takes the same first two steps, then only GenerateThumbnailJob. Zips
# become galleries.
#
# ScanService.run iterates library files and for each new video:
#   1. Checksum  — compute OpenSubtitles hash (sync, ~275ms remote)
#   2. DB insert — create Video record with path + checksum only
#   3. Enqueue background jobs (c and d on the :long queue, the rest on :media):
#      a. ProbeVideoJob      — ffprobe metadata (duration, codecs, resolution)
#      b. GenerateScreenshotJob — screenshot at 20% (or custom timecode)
#      c. GeneratePreviewJob — animated preview clip
#      d. GenerateSpriteJob  — sprite sheet + VTT for thumbnail scrubbing, if the library builds them
#
# Jobs are idempotent:
#   - ProbeVideoJob skips if duration is already set (video.probed?)
#   - GenerateScreenshotJob calls video.probe! inline if probe hasn't run yet
#
class ScanService
  FAILED_CHECKSUM = ("0" * 16).freeze

  class LogSubscriber < ActiveSupport::LogSubscriber
    def list_files(event)
      info "  List files (#{event.duration.round(1)}ms) #{event.payload[:library]}"
    end

    def checksum(event)
      info "  Checksum (#{event.duration.round(1)}ms) #{event.payload[:path]}"
    end

  end

  LogSubscriber.attach_to :scan_service

  # scan: the Scan to count in, which can also stop it. It then ends without having seen
  # every file.
  def self.run(library_id: nil, scan: nil)
    # Two small reads for each new file, so a remote library's would mostly be connecting
    HttpConnections.keep { scan_libraries(library_id, scan) }
  end

  def self.scan_libraries(library_id, scan)
    libraries = library_id ? Library.where(id: library_id) : Library.all
    libraries.each do |library|
      scan_paths = ActiveSupport::Notifications.instrument("list_files.scan_service", library: library.name) do
        library.backend.list_files(extensions: library.scan_extensions)
      end
      Rails.logger.info("Starting scan of #{scan_paths.count} files in #{library.name} (#{library.path})")
      filer = EpisodeFiler.new(library)
      slow = unknown_files(library, scan_paths)
      scan&.listed(scan_paths.count, slow: slow.size)
      scan_paths.each_with_index do |relative_path, done|
        break if scan && !scan.continue?(done, slow: slow.include?(relative_path))

        ScanService.new(path: relative_path, library: library, filer: filer).start
      rescue ScriptError, StandardError => e
        Rails.logger.error("Error scanning #{relative_path}: #{e.inspect} --> #{e.backtrace&.first}")
        Rails.error.report(e, handled: true, context: {library: library.name, path: relative_path})
      end
    end
  end
  private_class_method :scan_libraries

  # The files that will have to be read. If there are none, every file takes about as long.
  def self.unknown_files(library, paths)
    unknown = paths.to_set - library.media_files.pluck(:path) - Gallery.pluck(:path)
    unknown.presence || paths.to_set
  end
  private_class_method :unknown_files

  def self.generate_pictures(video)
    GenerateScreenshotJob.perform_later(video.id)
    GeneratePreviewJob.perform_later(video.id) if video.generates_previews?
    GenerateSpriteJob.perform_later(video.id) if video.seek_previews?
  end

  def initialize(path:, library:, filer: EpisodeFiler.new(library))
    @filer = filer
    @path = path
    @library = library
    @backend = library&.backend
  end

  def start
    @klass = path_class

    # Media items are identified by library and path; galleries have no library
    @file = find_file unless @klass == Gallery
    item = @file ? @file.media_item : (Gallery.find_by(path: @path) if @klass == Gallery)
    if item
      repair_failed_checksum(@file || item)
      file_video(item)
      generate_missing_thumbnail(item)
      return nil
    end

    checksum = ActiveSupport::Notifications.instrument("checksum.scan_service", path: @path) do
      calculate_checksum
    end

    matches = items_with(checksum)

    if @klass == Gallery
      return create_item(checksum, matches) if matches.empty?

      Rails.logger.info("#{@path} already exists.  Updating path...")
      matches.first.update!(path: @path)
      return nil
    end

    case (item = match(matches))
    when nil
      create_item(checksum, matches)
    when :unsure
      # Leave it for a later scan. Guessing could mix up two files, or lose the tags
      # of one that moved.
      Rails.logger.info("#{@path} looks like a file that can't be read right now.  Skipping...")
      nil
    else
      record_copy(item, checksum)
      file_video(item)
      generate_missing_thumbnail(item)
      generate_missing_seek_previews(item)
      nil
    end
  end

  private

  def find_file
    file = MediaFile.find_by(library: @library, path: @path)
    return file unless external_id

    known = MediaFile.find_by(library: @library, external_id: external_id)
    return file if file && file == known

    if file
      known&.update_columns(external_id: nil)
      file.update_columns(external_id: external_id)
      file
    elsif known
      # The server has the same file under another path
      item = known.media_item
      item.main_file?(known) ? item.update!(path: @path) : known.update!(path: @path)
      known.reload
    end
  end

  def external_id
    @external_id ||= @backend&.external_id(@path)
  end

  def items_with(checksum)
    Checksum.where(hash_value: checksum, checksum_type: :opensubtitles, hashable_type: @klass.polymorphic_name)
      .filter_map(&:hashable).uniq.grep(@klass)
  end

  # Which of the items with this file's checksum it belongs to, nil if it's something
  # new, or :unsure if the files that would tell can't be read.
  def match(items)
    answers = items.map { |item| [item, compare(item)] }

    [:same, :moved].each do |answer|
      item, = answers.find { |_, a| a == answer }
      return item if item
    end
    :unsure if answers.any? { |_, a| a == :unsure }
  end

  # :same if this is another copy of the item's file, :moved if the item's file is gone
  # and nothing says it was different, :different or :unsure
  def compare(item)
    # Imported items have no files until a scan finds them
    results = item.media_files.includes(:library).map { |file| compare_file(file) }
    return :moved if results.all?(:moved)

    [:same, :different].find { |result| results.include?(result) } || :unsure
  end

  def compare_file(file)
    status = file.status
    known = file.checksums.exists?(checksum_type: FileSampler::TYPE)
    return status == :missing ? :moved : :unsure unless known || status == :present

    FileSampler.fingerprint(file) == sampler.fingerprint ? :same : :different
  rescue FileSampler::Unreadable, SystemCallError => e
    Rails.logger.warn("Could not compare #{@path} with #{file.path}: #{e.message}")
    :unsure
  end

  def sampler
    @sampler ||= FileSampler.new(@backend, @path)
  end

  # Adds this file to the item's copies, and forgets those that are gone: if they all
  # are, the file has moved here.
  def record_copy(item, checksum)
    gone = item.media_files.includes(:library).select { |file| file.status == :missing }
    main = gone.find { |file| item.main_file?(file) }

    MediaItem.transaction do
      if main || item.library.nil?
        Rails.logger.info("#{@path} already exists.  Updating path...")
        # The main copy's record follows the file. See MediaItem#record_main_file.
        item.update!(path: @path, library: @library)
      else
        Rails.logger.info("#{@path} is another copy of #{item.path}.")
        item.media_files.create!(path: @path, library: @library)
      end
      (gone - [main]).each { |file| item.remove_file(file) }

      file = MediaFile.find_by!(path: @path, library: @library)
      file.update_columns(size: @size, external_id: external_id)
      file.record_checksum(:opensubtitles, checksum)
      file.record_checksum(FileSampler::TYPE, @sampler.fingerprint) if @sampler
    end
  end

  # known: the items with this checksum that this file turned out not to be
  def create_item(checksum, known)
    item = @klass.new(path: @path)
    if item.is_a?(MediaItem)
      item.library = @library
      item.assign_attributes(@backend.details(@path)) if @backend
      item.source_kind = @backend&.video_kind(@path) if item.is_a?(Video)
    end
    item.checksums.build(checksum_type: :opensubtitles, hash_value: checksum)

    # Another library's scan may have added the same file while this one was reading it
    added = @klass.transaction do
      next if (items_with(checksum) - known).any?

      item.save!
      item.media_files.update_all(size: @size, external_id: external_id) if item.is_a?(MediaItem)
      true
    end
    return start unless added

    Rails.logger.info("#{@path} doesn't exist.  Created new item.")
    file_video(item)

    case item
    when Video
      ProbeVideoJob.perform_later(item.id)
      self.class.generate_pictures(item)
    when Image
      GenerateThumbnailJob.perform_later(item.id)
    end

    @path
  end

  # Says which episode it is, and what its server calls it
  def file_video(item)
    return unless item.is_a?(Video)

    main = item.library_id == @library&.id && item.path == @path
    item.update!(source_kind: @backend&.video_kind(@path)) if main
    @filer.file(item, @path)
  end

  def generate_missing_thumbnail(item)
    case item
    when Video then GenerateScreenshotJob.perform_later(item.id) if item.screenshots.none?
    when Image then GenerateThumbnailJob.perform_later(item.id) unless item.thumbnail.attached?
    end
  end

  # The new copy may be in a library that builds them when the others' don't
  def generate_missing_seek_previews(item)
    return unless item.is_a?(Video) && !item.sprite_vtt.attached?

    GenerateSpriteJob.perform_later(item.id) if item.reload.seek_previews?
  end

  # Failed remote reads used to be stored as an all-zero hash.
  def repair_failed_checksum(owner)
    checksum = owner.checksums.find_by(checksum_type: :opensubtitles, hash_value: FAILED_CHECKSUM)
    checksum&.update!(hash_value: calculate_checksum)
  end

  def path_class
    extension = File.extname(@path).downcase.delete_prefix(".")
    return Gallery if extension == "zip"

    Canister::IMAGE_EXTENSIONS.include?(extension) ? Image : Video
  end

  def calculate_checksum
    Rails.logger.info("#{@path} not found.  Calculating checksum...")

    require "open_subtitles_hash"

    absolute_path = @backend&.absolute_path(@path) || @path

    if @backend&.local? || @backend.nil?
      @size = File.size?(absolute_path)
      OpenSubtitlesHash.compute_hash(absolute_path).downcase
    else
      calculate_remote_opensubtitles_hash
    end
  end

  def calculate_remote_opensubtitles_hash
    file_size = @size = @backend.file_size(@path)
    raise OpenSubtitlesHash::Error, "could not read size of #{@path}" unless file_size
    raise OpenSubtitlesHash::Error, "#{@path} is empty" if file_size.zero?

    chunk = OpenSubtitlesHash::CHUNK_SIZE
    first = @backend.read_range(@path, 0..[file_size, chunk].min - 1)
    last = @backend.read_range(@path, [file_size - chunk, 0].max..file_size - 1)

    OpenSubtitlesHash.hash_chunks(first, last, file_size)
  end
end
