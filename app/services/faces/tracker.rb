module Faces
  # Group per-frame face detections into tracklets using IoU between adjacent frames.
  # Intentionally geometry-only — no Kalman, no appearance features.
  # Within a tracklet every detection is the same physical face by construction.
  #
  # Each tracklet retains only its top-K representative frames (by quality) as they
  # stream in, not every frame, so the caller never holds a whole shot of JPEGs in
  # memory. A tracklet is handed back the moment it's reaped so its frames can be
  # embedded and released immediately.
  class Tracker
    IOU_THRESHOLD     = 0.3   # match a detection to an existing tracklet
    MAX_FRAME_GAP_S   = 1.5   # drop a tracklet that hasn't seen a hit in this long

    # reps: bounded Array<{t:, box:, jpeg:}> — the top-K detections by quality, each
    # holding a reference to its source frame's JPEG bytes (shared between tracklets
    # that share a frame, so no byte duplication).
    Tracklet = Struct.new(:id, :first_time, :last_time, :last_box, :reps, keyword_init: true) do
      def duration_s = last_time - first_time

      def add(t:, box:, jpeg:)
        self.first_time ||= t
        self.last_time = t
        self.last_box  = box
        reps << { t: t, box: box, jpeg: jpeg }
        return if reps.size <= RepresentativeSelector::MAX_PER_TRACKLET

        reps.delete(reps.min_by { |r| RepresentativeSelector.quality(r[:box]) })
      end
    end

    def initialize
      @tracklets = []
      @next_id   = 0
    end

    # detections: Array<Faces::Detection> at time t, all from the same `jpeg` frame.
    # Returns the tracklets reaped this step (closed; ready to embed and discard).
    def ingest(t:, detections:, jpeg:)
      reaped = reap(t)
      remaining = detections.dup

      @tracklets.each do |tracklet|
        best = remaining.max_by { |d| Tracker.iou(tracklet.last_box, d) }
        next unless best && Tracker.iou(tracklet.last_box, best) >= IOU_THRESHOLD

        tracklet.add(t: t, box: best, jpeg: jpeg)
        remaining.delete(best)
      end

      remaining.each do |det|
        tl = Tracklet.new(id: (@next_id += 1), reps: [])
        tl.add(t: t, box: det, jpeg: jpeg)
        @tracklets << tl
      end

      reaped
    end

    # Close out every still-live tracklet (end of shot).
    def finalize
      live = @tracklets
      @tracklets = []
      live
    end

    def self.iou(a, b)
      ix1 = [a.x1, b.x1].max
      iy1 = [a.y1, b.y1].max
      ix2 = [a.x2, b.x2].min
      iy2 = [a.y2, b.y2].min
      iw = ix2 - ix1
      ih = iy2 - iy1
      return 0.0 if iw <= 0 || ih <= 0

      inter = iw * ih
      union = a.width * a.height + b.width * b.height - inter
      inter.to_f / union
    end

    private

    def reap(now)
      still_live, dead = @tracklets.partition { |tl| now - tl.last_time <= MAX_FRAME_GAP_S }
      @tracklets = still_live
      dead
    end
  end
end
