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

  # Yields the bytes of an inclusive Range in chunks, without loading it whole.
  def stream_range(relative_path, range)
    raise NotImplementedError
  end

  # A URL the browser can fetch the file from by itself, such as a signed bucket
  # URL. nil means Canister has to relay the bytes.
  def direct_url(relative_path)
    nil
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
