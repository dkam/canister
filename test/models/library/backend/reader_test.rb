require "test_helper"

class Library::Backend::ReaderTest < ActiveSupport::TestCaseWithoutFixtures
  # Records every read_range call so tests can assert on round trips. That is the
  # whole point of the buffer: tag readers seek constantly, and a shim that maps
  # each read straight onto the backend turns one file into dozens of requests.
  class RecordingBackend < Library::Backend
    attr_reader :ranges, :size_calls

    def initialize(data)
      @data = data.b
      @ranges = []
      @size_calls = 0
    end

    def file_size(_relative_path)
      @size_calls += 1
      @data.bytesize
    end

    def read_range(_relative_path, range)
      @ranges << range

      case range
      when Range then @data.byteslice(range.begin, range.end - range.begin + 1)
      when Integer then @data.byteslice(range, 64 * 1024)
      else @data.dup
      end
    end
  end

  # A byte pattern with no long repeats, so a wrongly offset slice cannot pass.
  DATA = (0...4096).map { |i| (i % 251).chr }.join.b

  def build(data: DATA, window: 1024)
    backend = RecordingBackend.new(data)
    [backend, Library::Backend::Reader.new(backend, "music/song.mp3", window: window)]
  end

  test "reads the whole file when given no length" do
    _backend, io = build

    assert_equal DATA, io.read
  end

  test "read returns exactly the requested bytes and advances pos" do
    _backend, io = build

    assert_equal DATA.byteslice(0, 10), io.read(10)
    assert_equal 10, io.pos
    assert_equal DATA.byteslice(10, 10), io.read(10)
    assert_equal 20, io.pos
  end

  test "seek moves to an absolute offset" do
    _backend, io = build

    io.seek(2000)

    assert_equal 2000, io.pos
    assert_equal DATA.byteslice(2000, 16), io.read(16)
  end

  test "seek honours SEEK_CUR" do
    _backend, io = build

    io.read(100)
    io.seek(50, ::IO::SEEK_CUR)

    assert_equal 150, io.pos
    assert_equal DATA.byteslice(150, 8), io.read(8)
  end

  test "seek honours SEEK_END" do
    _backend, io = build

    io.seek(-16, ::IO::SEEK_END)

    assert_equal DATA.bytesize - 16, io.pos
    assert_equal DATA.byteslice(-16, 16), io.read(16)
  end

  test "rewind returns to the start" do
    _backend, io = build

    io.read(500)
    io.rewind

    assert_equal 0, io.pos
    assert_equal DATA.byteslice(0, 4), io.read(4)
  end

  test "read past the end returns nil" do
    _backend, io = build

    io.seek(DATA.bytesize)

    assert_nil io.read(10)
  end

  test "read with no length at the end returns an empty string" do
    _backend, io = build

    io.seek(DATA.bytesize)

    assert_equal "", io.read
  end

  test "a read straddling the end returns only what remains" do
    _backend, io = build

    io.seek(DATA.bytesize - 5)

    assert_equal DATA.byteslice(-5, 5), io.read(100)
  end

  test "eof? is true only once the end is reached" do
    _backend, io = build

    refute io.eof?
    io.seek(DATA.bytesize - 1)
    refute io.eof?
    io.read(1)
    assert io.eof?
  end

  test "getbyte returns an integer and advances one byte" do
    _backend, io = build

    io.seek(300)

    assert_equal DATA.getbyte(300), io.getbyte
    assert_equal 301, io.pos
  end

  test "getbyte returns nil at the end" do
    _backend, io = build

    io.seek(DATA.bytesize)

    assert_nil io.getbyte
  end

  test "size is fetched from the backend only once" do
    backend, io = build

    3.times { io.size }

    assert_equal DATA.bytesize, io.size
    assert_equal 1, backend.size_calls
  end

  test "sequential reads within one window cost a single round trip" do
    backend, io = build(window: 1024)

    16.times { io.read(32) }

    assert_equal 1, backend.ranges.size, "expected one fetch, got #{backend.ranges.inspect}"
  end

  test "seeking backwards within the buffered window does not refetch" do
    backend, io = build(window: 1024)

    io.read(512)
    io.seek(0)
    io.read(512)

    assert_equal 1, backend.ranges.size
  end

  test "a read larger than the window bypasses the buffer in one fetch" do
    backend, io = build(window: 1024)

    data = io.read(3000)

    assert_equal DATA.byteslice(0, 3000), data
    assert_equal 1, backend.ranges.size
  end

  test "reading the whole file does not fetch it window by window" do
    backend, io = build(window: 1024)

    assert_equal DATA, io.read
    assert_equal 1, backend.ranges.size
  end

  test "never requests bytes beyond the end of the file" do
    backend, io = build(window: 1024)

    io.seek(DATA.bytesize - 10)
    io.read(10)

    backend.ranges.grep(Range).each do |range|
      assert_operator range.end, :<, DATA.bytesize, "requested past EOF: #{range}"
    end
  end

  test "returns binary data regardless of what the backend hands back" do
    backend = RecordingBackend.new(DATA)
    # Net::HTTP will hand back a UTF-8 tagged body when the server says so.
    def backend.read_range(relative_path, range)
      super.force_encoding(Encoding::UTF_8)
    end
    io = Library::Backend::Reader.new(backend, "music/song.mp3", window: 1024)

    assert_equal Encoding::BINARY, io.read(16).encoding
  end

  test "dup gets an independent position" do
    _backend, io = build

    io.read(100)
    copy = io.dup
    copy.rewind

    assert_equal 0, copy.pos
    assert_equal 100, io.pos
    assert_equal DATA.byteslice(100, 4), io.read(4)
  end

  test "path exposes the relative path so format can be read from the extension" do
    _backend, io = build

    assert_equal "music/song.mp3", io.path
  end

  test "open yields the io and returns the block value" do
    backend = RecordingBackend.new(DATA)

    result = Library::Backend::Reader.open(backend, "music/song.mp3") { |io| io.read(4) }

    assert_equal DATA.byteslice(0, 4), result
  end

  # wahwah's LazyRead does `@file_io.closed? && @file_io.is_a?(File)`, which
  # evaluates closed? on whatever it was handed. Without it, reading a tag blows
  # up with NoMethodError rather than doing anything useful.
  test "responds to closed? so File-shaped callers can probe it" do
    _backend, io = build

    refute io.closed?
    io.close
    assert io.closed?
  end

  test "reading after close raises IOError" do
    _backend, io = build

    io.close

    assert_raises(IOError) { io.read(4) }
  end

  test "open closes the io after the block" do
    backend = RecordingBackend.new(DATA)
    captured = nil

    Library::Backend::Reader.open(backend, "music/song.mp3") { |io| captured = io }

    assert captured.closed?
  end

  test "raises when the backend cannot size the file" do
    backend = RecordingBackend.new(DATA)
    def backend.file_size(_relative_path) = nil
    io = Library::Backend::Reader.new(backend, "music/missing.mp3")

    assert_raises(Library::Backend::Reader::UnreadableError) { io.size }
  end

  test "raises when the backend cannot read a range" do
    backend = RecordingBackend.new(DATA)
    def backend.read_range(_relative_path, _range) = nil
    io = Library::Backend::Reader.new(backend, "music/song.mp3")

    assert_raises(Library::Backend::Reader::UnreadableError) { io.read(10) }
  end
end
