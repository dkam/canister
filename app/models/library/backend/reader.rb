# An IO-shaped view over any Library::Backend, so code that wants to read bytes
# out of a file does not care whether the file is on disk, behind WebDAV or in a
# bucket. The backend only has to answer two methods:
#
#   backend.read_range(relative_path, range) # => String
#   backend.file_size(relative_path)         # => Integer
#
# The point of the buffer is round trips. Metadata parsers seek constantly —
# walking ID3 frames or MP4 atoms means dozens of small reads scattered through
# the head and tail of the file — and mapping each of those onto read_range
# turns one file into dozens of HTTP requests. Reads are served out of a window
# instead, and only a miss goes to the backend. Reads larger than the window
# skip the buffer entirely rather than filling it a window at a time.
#
# Bytes are always returned binary, whatever the backend hands back: Net::HTTP
# tags a body with whatever encoding the server claimed, and a UTF-8 tagged
# string byteslices wrongly.
#
# Lazily read data (embedded cover art, say) is fetched on access, so anything
# you want from a parser must be read before the io closes.
class Library::Backend::Reader
  class UnreadableError < StandardError; end

  DEFAULT_WINDOW = 256 * 1024

  attr_reader :path, :window

  def self.open(backend, relative_path, window: DEFAULT_WINDOW)
    io = new(backend, relative_path, window: window)
    return io unless block_given?

    begin
      yield io
    ensure
      io.close
    end
  end

  def initialize(backend, relative_path, window: DEFAULT_WINDOW)
    raise ArgumentError, "window must be positive" unless window.to_i.positive?

    @backend = backend
    @path = relative_path
    @window = window.to_i
    @pos = 0
    @closed = false
    @buffer = nil
    @buffer_start = nil
  end

  def size
    @size ||= @backend.file_size(@path) ||
      raise(UnreadableError, "could not determine size of #{@path}")
  end

  attr_reader :pos

  def eof?
    pos >= size
  end

  def closed?
    @closed
  end

  def close
    @closed = true
    @buffer = nil
    @buffer_start = nil
    nil
  end

  def rewind
    seek(0)
    0
  end

  def seek(amount, whence = ::IO::SEEK_SET)
    check_open!

    @pos = case whence
    when ::IO::SEEK_SET then amount
    when ::IO::SEEK_CUR then @pos + amount
    when ::IO::SEEK_END then size + amount
    else raise ArgumentError, "unknown whence: #{whence.inspect}"
    end

    raise Errno::EINVAL if @pos.negative?

    0
  end

  def read(length = nil)
    check_open!

    return read_to_end if length.nil?
    raise ArgumentError, "negative length #{length}" if length.negative?
    return "".b if length.zero?
    return nil if eof?

    length = [length, size - @pos].min

    # Big reads would otherwise be assembled a window at a time, which is the
    # opposite of what the buffer is for.
    return take(fetch(@pos, length)) if length >= @window

    buffered_read(length)
  end

  def getbyte
    read(1)&.getbyte(0)
  end

  private

  def check_open!
    raise IOError, "closed stream" if @closed
  end

  def read_to_end
    return "".b if eof?

    take(fetch(@pos, size - @pos))
  end

  def buffered_read(length)
    out = +"".b

    while out.bytesize < length
      fill(@pos) unless buffered?(@pos)

      chunk = @buffer.byteslice(@pos - @buffer_start, length - out.bytesize)
      raise UnreadableError, "short read at #{@pos} of #{@path}" if chunk.nil? || chunk.empty?

      out << chunk
      @pos += chunk.bytesize
    end

    out
  end

  def buffered?(offset)
    @buffer && offset >= @buffer_start && offset < @buffer_start + @buffer.bytesize
  end

  def fill(offset)
    # Assigned, never mutated in place, so a dup can share the warm buffer.
    @buffer = fetch(offset, [@window, size - offset].min)
    @buffer_start = offset
  end

  def fetch(offset, length)
    data = @backend.read_range(@path, offset..(offset + length - 1))
    raise UnreadableError, "could not read #{@path} at #{offset}+#{length}" if data.nil?

    data.b
  end

  def take(data)
    @pos += data.bytesize
    data
  end
end
