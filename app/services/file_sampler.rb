# Tells whether two files with the same OpenSubtitles hash really are the same. That
# hash only covers a file's size and its first and last 64 KB, so this reads samples
# spread through the whole file.
class FileSampler
  Unreadable = Class.new(StandardError)

  SAMPLES = 8
  SAMPLE_SIZE = 16.kilobytes
  # Names how the samples were taken too. Change it if any of that changes, so that new
  # values are never compared with old ones.
  TYPE = "xxh64_samples_8x16k"

  # The file's fingerprint, read once and then kept with its other checksums
  def self.fingerprint(media_file)
    media_file.checksums.find_by(checksum_type: TYPE)&.hash_value ||
      new(media_file.backend, media_file.path).fingerprint.tap { |value| media_file.record_checksum(TYPE, value) }
  end

  def initialize(backend, path)
    @backend = backend
    @path = path
  end

  def fingerprint
    @fingerprint ||= begin
      size = @backend.file_size(@path)
      raise Unreadable, "could not read size of #{@path}" unless size&.positive?

      samples = ranges(size).map { |range| read(range) }
      format("%016x", XXhash.xxh64([size].pack("Q<") + samples.join))
    end
  end

  private

  # The first and last samples are the two ends of the file. A small file is read whole.
  def ranges(size)
    return [0..size - 1] if size <= SAMPLES * SAMPLE_SIZE

    Array.new(SAMPLES) do |index|
      start = (size - SAMPLE_SIZE) * index / (SAMPLES - 1)
      start..start + SAMPLE_SIZE - 1
    end
  end

  def read(range)
    bytes = @backend.read_range(@path, range)
    raise Unreadable, "could not read #{range} of #{@path}" unless bytes&.bytesize == range.size

    bytes.b
  end
end
