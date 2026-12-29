# A still or animated picture. The original file is what the browser shows, so
# only a thumbnail is generated.
class Image < MediaItem
  has_one_attached :thumbnail

  scope :animated, ->(value) { where(animated: Array(value).first.to_s == "true") }

  def content_type
    Canister::IMAGE_CONTENT_TYPES.fetch(File.extname(source_path).downcase, "application/octet-stream")
  end

  # See Library::Backend#direct_url
  def direct_url
    backend&.direct_url(source_path)
  end

  def file_size
    library ? backend.file_size(source_path) : File.size?(path)
  end

  # Enumerator over the bytes of the original file
  def each_chunk(size, &block)
    return enum_for(:each_chunk, size) unless block

    range = 0..(size - 1)
    library ? backend.stream_range(source_path, range, &block) : Library::LocalBackend.stream_file(path, range, &block)
  end

  # The whole original file, or nil if it can't be read
  def read_file
    return backend.read_range(source_path, nil)&.b if library

    File.binread(path) if File.exist?(path)
  end
end
