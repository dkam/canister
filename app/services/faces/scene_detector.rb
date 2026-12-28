require "shellwords"

module Faces
  # Detect shot boundaries with ffmpeg's scene filter.
  # Returns an array of Shot structs covering the full video duration.
  # Adjacent shots shorter than MIN_SHOT_SECONDS get merged (kills strobe noise).
  class SceneDetector
    Shot = Struct.new(:start_s, :end_s, keyword_init: true) do
      def duration = end_s - start_s
    end

    SCENE_THRESHOLD  = 0.3
    MIN_SHOT_SECONDS = 0.5

    def self.detect(path:, duration:)
      cuts = raw_cuts(path)
      boundaries = ([0.0] + cuts + [duration.to_f]).uniq.sort
      shots = boundaries.each_cons(2).map { |a, b| Shot.new(start_s: a, end_s: b) }
      merge_short(shots)
    end

    def self.raw_cuts(path)
      cmd = "ffmpeg -hide_banner -nostats -i #{Shellwords.escape(path)} " \
            "-vf \"select='gt(scene,#{SCENE_THRESHOLD})',showinfo\" " \
            "-f null - 2>&1"
      `#{cmd}`.scan(/pts_time:(\d+\.?\d*)/).flatten.map(&:to_f)
    end

    def self.merge_short(shots)
      shots.each_with_object([]) do |shot, acc|
        if acc.any? && shot.duration < MIN_SHOT_SECONDS
          acc.last.end_s = shot.end_s
        else
          acc << shot.dup
        end
      end
    end
  end
end
