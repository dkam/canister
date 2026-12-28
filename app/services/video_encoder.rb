# Selects the best available H.264 encoder and builds video encode args,
# shared by every on-the-fly transcode path (HLS segments + progressive MP4).
#
# Detection runs once per process (probing `ffmpeg -encoders`) and is memoized.
# On macOS this picks the hardware `h264_videotoolbox` encoder; everywhere else
# (and if the hardware encoder isn't present) it falls back to software libx264.
#
# Mirrors how upstream stash (pkg/ffmpeg/codec_hardware.go) and StreamVault both
# prefer a hardware H.264 encoder for live transcoding.
class VideoEncoder
  # Cap the re-encode resolution. A source larger than this box is scaled down
  # (aspect preserved, never upscaled); a smaller source passes through. Without
  # a cap, a 4K source is encoded at full 4K, which melts the CPU path.
  MAX_WIDTH = ENV.fetch("CANISTER_MAX_TRANSCODE_WIDTH", "1920").to_i
  MAX_HEIGHT = ENV.fetch("CANISTER_MAX_TRANSCODE_HEIGHT", "1080").to_i

  class << self
    # ffmpeg video args for either a stream-copy or a re-encode.
    #
    # copy:            when true, remux the source video untouched (`-c:v copy`).
    # force_keyframes: segment length in seconds. When set, force a closed-GOP
    #                  keyframe on every boundary (HLS needs this so segments are
    #                  independently decodable and align with the manifest grid).
    #                  Pass nil for progressive MP4, which doesn't segment.
    # scale:           cap resolution to MAX_WIDTH x MAX_HEIGHT (re-encode only).
    def video_opts(copy:, force_keyframes: nil, scale: true)
      # No bitstream filter on copy: ffmpeg auto-applies h264_mp4toannexb when
      # muxing to MPEG-TS from MP4 sources, and forcing it on MKV inputs (already
      # Annex-B) can corrupt segments.
      return %w[-c:v copy] if copy

      args = []
      args += scale_filter if scale
      args += keyframe_opts(force_keyframes) if force_keyframes
      args + encoder_opts
    end

    # True when a hardware encoder was selected.
    def hardware?
      encoder != "libx264"
    end

    # The selected encoder name (memoized for the life of the process).
    def encoder
      @encoder ||= detect_encoder
    end

    # Force re-detection (tests).
    def reset!
      @encoder = nil
    end

    private

    def encoder_opts
      case encoder
      when "h264_videotoolbox"
        # VideoToolbox ignores -crf; drive quality with a target bitrate. yuv420p
        # keeps 10-bit HEVC sources browser-decodable (otherwise yuv420p10le).
        %w[-c:v h264_videotoolbox -b:v 6000k -pix_fmt yuv420p]
      else
        # -pix_fmt yuv420p: 10-bit sources otherwise emit yuv420p10le, which no
        #   browser can decode (black/failed playback).
        # -sc_threshold 0: disable scene-cut keyframes so keyframes land ONLY on
        #   the forced segment boundaries, keeping segments aligned to the manifest.
        %w[-c:v libx264 -preset veryfast -crf 23 -pix_fmt yuv420p -sc_threshold 0]
      end
    end

    def keyframe_opts(seconds)
      ["-flags", "+cgop", "-force_key_frames", "expr:gte(t,n_forced*#{seconds})"]
    end

    # Fit within the MAX box, preserve aspect, never upscale, keep dimensions even.
    # The box turns on its side for portrait video, so a 1080x1920 phone clip
    # isn't squeezed into 1080 lines.
    def scale_filter
      ["-vf", "scale=w='if(gte(iw,ih),min(#{MAX_WIDTH},iw),min(#{MAX_HEIGHT},iw))':" \
              "h='if(gte(iw,ih),min(#{MAX_HEIGHT},ih),min(#{MAX_WIDTH},ih))':" \
              "force_original_aspect_ratio=decrease:force_divisible_by=2"]
    end

    def detect_encoder
      return "libx264" unless RUBY_PLATFORM.include?("darwin")
      encoder_available?("h264_videotoolbox") ? "h264_videotoolbox" : "libx264"
    rescue => e
      Rails.logger.warn "VideoEncoder: hardware detection failed (#{e.class}: #{e.message}), using libx264"
      "libx264"
    end

    def encoder_available?(name)
      out = `ffmpeg -hide_banner -encoders 2>/dev/null`
      found = out.include?(name)
      Rails.logger.info "VideoEncoder: selected #{found ? name : "libx264"}"
      found
    rescue
      false
    end
  end
end
