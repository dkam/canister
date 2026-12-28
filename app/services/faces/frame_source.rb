module Faces
  # Reads frames from many moments of one video, downloading as little as it can
  class FrameSource
    # Moments at least this many seconds apart can each use the last keyframe before
    # them. Any other frame needs everything since that keyframe downloaded too.
    # Closer together than this, several moments could land on the same keyframe.
    KEYFRAME_GAP = 15

    # Whether many frames can be read without downloading much. It's a guess for a
    # remote video that hasn't been opened yet.
    def self.quick?(video) = video.local? || Mp4Index.for?(video)

    def self.open(video, moments)
      source = new(video, moments)
      yield source
    ensure
      source&.close
    end

    def initialize(video, moments)
      @input = video.ffmpeg_input
      @remote = video.remote?
      @use_keyframes = moments.many? && moments.each_cons(2).all? { |a, b| (b - a).round(1) >= KEYFRAME_GAP }
      @index = Mp4Index.open(video, moments) if @use_keyframes && @remote
    end

    def quick? = !@remote || !@index.nil?

    # The time the frame is from in seconds, and its JPEG. nil if it can't be read.
    def read(moment)
      @index&.read(moment) || [moment, grab(moment)]
    rescue FrameScan::FrameUnavailable
      nil
    end

    def close
      @index&.close
    end

    private

    def grab(moment)
      # With an index, only the moments that have no keyframe of their own get here
      return FrameScan.grab(@input, at: moment) unless @use_keyframes && @index.nil?

      FrameScan.grab(@input, at: moment, keyframe: true)
    end
  end
end
