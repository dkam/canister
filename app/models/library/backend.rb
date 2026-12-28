class Library::Backend
  attr_reader :library

  def initialize(library)
    @library = library
  end

  def list_files(extensions:)
    raise NotImplementedError
  end

  def file_exists?(relative_path)
    raise NotImplementedError
  end

  # :present, :missing or :unknown (storage unreachable or gave no clear answer).
  # Anything destructive must act only on :missing.
  def file_status(relative_path)
    raise NotImplementedError
  end

  # Whether the library's root can be read and holds something. An empty root
  # counts as unavailable, because that is what an unmounted volume looks like.
  def available?
    raise NotImplementedError
  end

  def ffmpeg_input(relative_path)
    raise NotImplementedError
  end

  def file_size(relative_path)
    raise NotImplementedError
  end

  def read_range(relative_path, range)
    raise NotImplementedError
  end

  def absolute_path(relative_path)
    raise NotImplementedError
  end

  def local?
    false
  end

  def remote?
    !local?
  end
end
