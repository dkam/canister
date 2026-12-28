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

    Video.where(library_id: nil).find_each { |video| remove_if_missing(video) }

    Library.find_each do |library|
      unless available?(library)
        Rails.logger.warn("Skipping #{library.name}: #{library.path} is unreachable or empty")
        next
      end

      library.videos.find_each { |video| remove_if_missing(video) }
    end
  end

  def available?(library)
    library.backend.available?
  rescue => e
    Rails.logger.warn("Could not check #{library.name}: #{e.message}")
    false
  end

  # Destroying a video loses its tags, markers and ratings, so only do it when
  # the storage positively says the file is gone.
  def remove_if_missing(video)
    case video.media_status
    when :missing
      Rails.logger.info("Video #{video.path} no longer exists.")
      video.destroy
    when :unknown
      Rails.logger.warn("Could not tell whether #{video.path} exists.  Keeping it.")
    end
  end
end
