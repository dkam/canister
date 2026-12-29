require "open3"

module Faces
  # Reads keyframes from an MP4 on a remote library, downloading its index only once.
  #
  # FFmpeg downloads the whole index each time it opens a film. For a long film
  # that is megabytes, to get at one picture of a few hundred kilobytes. This keeps
  # a local stand-in for the film instead: the same layout and size, but empty
  # apart from the index and the keyframes that have been asked for.
  class Mp4Index
    class Unusable < StandardError; end

    EXTENSIONS = %w[.mp4 .m4v .mov].freeze
    MAX_INDEX_SIZE = 64.megabytes
    # The index and the media are normally among the first few parts of the file
    MAX_PARTS = 20

    Keyframe = Struct.new(:at, :size, :position)

    # Whether this is the kind of file that has an index to share
    def self.for?(video) = EXTENSIONS.include?(File.extname(video.source_path).downcase)

    # nil if the video isn't an MP4, or its index can't be used
    def self.open(video, moments)
      return unless for?(video)

      index = new(video, moments)
      index.prepare
      index
    rescue Unusable, FrameScan::FrameUnavailable => e
      Rails.logger.info("Reading video #{video.id} without its index: #{e.message}")
      index&.close
      nil
    end

    # moments: the times in seconds that will be asked for
    def initialize(video, moments)
      @backend = video.backend
      @path = video.source_path
      @moments = moments
      @film = Tempfile.create(["film", File.extname(video.source_path)], binmode: true)
    end

    def prepare
      @size = @backend.file_size(@path) or raise FrameScan::FrameUnavailable, "Couldn't get the file's size"
      @film.truncate(@size)
      copy_index
      @keyframes = find_keyframes
    end

    # The last keyframe before one of the moments, as its own time in seconds and a
    # JPEG. nil if there isn't one that no earlier moment has, or it can't be decoded.
    def read(moment)
      return unless (keyframe = @keyframes[moment])

      @film.pwrite(download(keyframe.position, keyframe.size), keyframe.position)
      jpeg = decode(keyframe)
      [keyframe.at.to_f, jpeg] if jpeg.present?
    end

    def close
      @film.close
      File.unlink(@film.path)
    end

    private

    # An MP4 is a list of parts, each starting with its length and type. "moov" is
    # the index and "mdat" the media. FFmpeg reads the parts in turn until it has
    # seen both, so the others need their start but not what's in them.
    def copy_index
      position = 0
      found = []
      MAX_PARTS.times do
        break if (%w[moov mdat] - found).empty? || position + 16 > @size

        start = download(position, 16)
        type = start[4, 4]
        length = start.unpack1("N")
        length = start[8, 8].unpack1("Q>") if length == 1
        length = @size - position if length.zero? # runs to the end of the file
        raise Unusable, "not laid out like an MP4" if length < 8 || position + length > @size
        raise Unusable, "its index is too big" if type == "moov" && length > MAX_INDEX_SIZE

        whole = type == "moov" || (type == "ftyp" && length < 1.kilobyte)
        @film.pwrite(whole ? download(position, length) : start, position)
        found << type
        position += length
      end
      raise Unusable, "it has no index" unless (%w[moov mdat] - found).empty?
    end

    # Two moments can fall after the same keyframe. Only the first one gets it.
    def find_keyframes
      out, = Open3.capture2(
        "ffprobe", "-v", "quiet", "-select_streams", "V:0",
        "-read_intervals", @moments.map { |at| "#{at}%+#1" }.join(","),
        "-show_entries", "packet=pts_time,size,pos", "-of", "csv=p=0", @film.path
      )
      keyframes = out.lines.map do |line|
        at, size, position = line.strip.split(",")
        Keyframe.new(at, Integer(size), Integer(position))
      end
      usable = keyframes.size == @moments.size && keyframes.all? { |k| Float(k.at) && k.size.positive? && k.position + k.size <= @size }
      raise Unusable, "its index doesn't list every moment" unless usable

      @moments.zip(keyframes).uniq { |_, keyframe| keyframe.position }.to_h
    rescue ArgumentError, TypeError # "N/A", or a missing field
      raise Unusable, "its index can't be read"
    end

    def download(position, length)
      bytes = String.new(capacity: length, encoding: Encoding::BINARY)
      @backend.stream_range(@path, position..(position + length - 1)) { |chunk| bytes << chunk }
      raise IOError, "got #{bytes.bytesize} bytes, not #{length}" unless bytes.bytesize == length

      bytes
    rescue => e # each backend has its own network errors
      raise FrameScan::FrameUnavailable, "Couldn't download part of the file (#{e.class})"
    end

    # Copies the keyframe out before decoding it. A decoder given the stand-in would
    # go on through all the empty space after the keyframe, looking for more.
    def decode(keyframe)
      copy = ["ffmpeg", "-v", "quiet", "-nostdin", "-seek_timestamp", "1", "-ss", keyframe.at, "-i", @film.path,
        "-map", "0:V:0", "-c", "copy", "-frames:v", "1", "-f", "nut", "pipe:1"]
      to_jpeg = ["ffmpeg", "-v", "quiet", "-f", "nut", "-i", "pipe:0", "-fps_mode", "passthrough", *FrameScan::JPEG_OUTPUT]
      Open3.pipeline_r(copy, to_jpeg) { |out, _| out.binmode.read }
    end
  end
end
