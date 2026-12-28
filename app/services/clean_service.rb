class CleanService
  def initialize
  end

  def start
    remove_deleted
    clean_directory(Canister::STASH_SCREENSHOTS_DIRECTORY)
    clean_directory(Canister::STASH_VTT_DIRECTORY)
    clean_directory(Canister::STASH_TRANSCODE_DIRECTORY)
    nil
  end

  private

  def clean_directory(dir)
    return unless Dir.exist?(dir)

    Rails.logger.info("Cleaning #{dir}")

    Dir.foreach(dir) { |f|
      if /([a-z0-9]{25})/ =~ f
        unless Video.exists?(id: $1)
          Rails.logger.info("Video #{$1} no longer exists")
          FileUtils.rm_r [File.join(dir, f)]
        end
      end
    }
  end

  def remove_deleted
    Rails.logger.info("Removing metadata for deleted media")

    MediaItem.where(library_id: nil).find_each { |item| remove_if_missing(item) }

    Library.find_each do |library|
      unless populated?(library)
        Rails.logger.warn("Skipping #{library.name}: #{library.path} is unreachable or empty")
        next
      end

      library.media_items.find_each { |item| remove_if_missing(item) }
    end
  end

  def populated?(library)
    library.backend.populated?
  rescue => e
    Rails.logger.warn("Could not check #{library.name}: #{e.message}")
    false
  end

  # Destroying a record loses its tags, markers and ratings, so only do it when
  # the storage positively says the file is gone.
  def remove_if_missing(item)
    case item.media_status
    when :missing
      Rails.logger.info("#{item.class} #{item.path} no longer exists.")
      item.destroy
    when :unknown
      Rails.logger.warn("Could not tell whether #{item.path} exists.  Keeping it.")
    end
  end
end
