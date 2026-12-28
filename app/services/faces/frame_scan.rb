require "open3"
require "vips"

module Faces
  # Finds the faces in one frame of a video
  class FrameScan
    class FrameUnavailable < StandardError; end

    WIDTH = 1280
    MIN_SCORE = 0.6
    # Extra room around the face, so a person can recognise who it is
    CROP_MARGIN = 0.35
    NETWORK_TIMEOUT = 15 # seconds
    JPEG_OUTPUT = ["-frames:v", "1", "-vf", "scale=#{WIDTH}:-2", "-q:v", "2", "-f", "image2pipe", "-vcodec", "mjpeg", "pipe:1"].freeze

    # Box coordinates are fractions of the frame
    Found = Struct.new(:at_ms, :x, :y, :width, :height, :score, :embedding, :crop, keyword_init: true) do
      # How useful the face is to look at: a big, clear one beats a small one
      def quality = score * Math.sqrt(width * height)
    end

    def self.call(video, at:)
      faces_in(grab(video.ffmpeg_input, at: at), at: at)
    end

    # JPEG bytes of the frame at a time in seconds. With keyframe, it's the last
    # keyframe before then, which is quicker to get.
    def self.grab(input, at:, keyframe: false)
      timeout = input.start_with?("http") ? ["-rw_timeout", (NETWORK_TIMEOUT * 1_000_000).to_s] : []
      jpeg, status = Open3.capture2(
        "ffmpeg", "-v", "quiet", *timeout, *(["-noaccurate_seek"] if keyframe), "-ss", at.to_f.to_s, "-i", input,
        # Or FFmpeg drops the keyframe for being too early
        *(["-fps_mode", "passthrough"] if keyframe), *JPEG_OUTPUT,
        binmode: true, stdin_data: ""
      )
      raise FrameUnavailable, "No frame at #{at.to_f.round(1)}s" unless status.success? && jpeg.present?

      jpeg
    end

    def self.faces_in(jpeg, at:)
      frame = Vips::Image.new_from_buffer(jpeg, "")

      ScrfdDetector.detect(jpeg, min_score: MIN_SCORE).filter_map do |box|
        next if box.landmarks.blank?

        x = box.x1.clamp(0, frame.width)
        y = box.y1.clamp(0, frame.height)
        Found.new(
          at_ms: (at.to_f * 1000).round,
          x: x / frame.width.to_f,
          y: y / frame.height.to_f,
          width: (box.x2.clamp(0, frame.width) - x) / frame.width.to_f,
          height: (box.y2.clamp(0, frame.height) - y) / frame.height.to_f,
          score: box.score,
          embedding: Similarity.normalize(ArcFaceEmbedder.embed(jpeg, box.landmarks)),
          crop: crop(frame, box)
        )
      end
    end

    def self.crop(frame, box)
      margin = [box.width, box.height].max * CROP_MARGIN
      left = (box.x1 - margin).floor.clamp(0, frame.width - 1)
      top = (box.y1 - margin).floor.clamp(0, frame.height - 1)
      right = (box.x2 + margin).ceil.clamp(left + 1, frame.width)
      bottom = (box.y2 + margin).ceil.clamp(top + 1, frame.height)
      frame.crop(left, top, right - left, bottom - top).jpegsave_buffer(Q: 88)
    end
    private_class_method :crop
  end
end
