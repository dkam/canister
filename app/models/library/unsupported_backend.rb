# Null backend for library kinds that have no implementation yet
# (jellyfin, plex, dlna) or any unknown kind. Keeps the app from
# crashing when a faulty/unsupported library is added — every operation
# is a safe no-op and the backend reports itself as unsupported so the UI
# can show proper messaging.
class Library::UnsupportedBackend < Library::Backend
  def supported?
    false
  end

  def copyable?
    false
  end

  def available?
    false
  end

  def list_files(extensions:)
    []
  end

  def file_exists?(relative_path)
    false
  end

  def file_status(relative_path)
    :unknown
  end

  def populated?
    false
  end

  def ffmpeg_input(relative_path)
    nil
  end

  def file_size(relative_path)
    nil
  end

  def read_range(relative_path, range)
    nil
  end

  def absolute_path(relative_path)
    nil
  end
end
