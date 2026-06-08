require "shellwords"

module Faces
  # Pull JPEG frames from a video for the face pipeline.
  #
  # extract_stream does ONE decode pass (ffmpeg fps filter) and pipes every sampled
  # frame straight out as MJPEG — no per-frame seeking (which on a remote source
  # means re-opening the stream hundreds of times) and no frames staged to disk.
  class FrameExtractor
    DEFAULT_WIDTH = 960
    READ_CHUNK    = 64 * 1024

    # Single-pass sample at `fps`, streamed. Runs ffmpeg with an MJPEG pipe and
    # yields [t_ms, jpeg_bytes] for each frame in order. Emitted frame i (0-based)
    # lands at input time i/fps, which is how we recover each frame's timestamp.
    def self.extract_stream(path:, fps:, width: DEFAULT_WIDTH)
      cmd = "ffmpeg -v quiet -i #{quoted(path)} " \
            "-vf fps=#{fps},scale=#{width}:-2 -qscale:v 3 -f image2pipe -vcodec mjpeg pipe:1"

      idx = 0
      IO.popen(cmd, "rb") do |io|
        buffer = +"".b
        while (chunk = io.read(READ_CHUNK))
          buffer << chunk
          while (jpeg = shift_jpeg!(buffer))
            yield ((idx.to_f / fps) * 1000).round, jpeg
            idx += 1
          end
        end
      end
      raise "ffmpeg frame extraction failed: #{$?}" unless $?.success?
    end

    # Pull one complete JPEG (SOI 0xFFD8 … EOI 0xFFD9) off the front of `buffer`,
    # mutating it to drop the consumed bytes. Returns nil when no full frame is
    # buffered yet. EOI is unambiguous: within entropy-coded data every 0xFF is
    # byte-stuffed (0xFF00) or a restart marker, so 0xFFD9 only ever marks a real
    # end-of-image.
    def self.shift_jpeg!(buffer)
      soi = buffer.index("\xFF\xD8".b) or return nil
      eoi = buffer.index("\xFF\xD9".b, soi + 2) or return nil
      jpeg = buffer.byteslice(soi, eoi + 2 - soi)
      buffer.replace(buffer.byteslice(eoi + 2..) || +"".b)
      jpeg
    end

    # ffmpeg can emit nothing (or a partial chunk) when a sampled timestamp lands
    # between sparse webm keyframes. Skip anything that isn't a real JPEG so one bad
    # frame doesn't abort the whole video.
    def self.jpeg?(bytes)
      bytes && bytes.bytesize > 2 && bytes.getbyte(0) == 0xFF && bytes.getbyte(1) == 0xD8
    end

    def self.quoted(path)
      path.to_s.start_with?("http") ? "\"#{path}\"" : Shellwords.escape(path)
    end
  end
end
