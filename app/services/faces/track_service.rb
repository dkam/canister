require "vips"

module Faces
  # The whole face pipeline in one streaming pass: decode the video ONCE (ffmpeg
  # MJPEG pipe), detect + track faces per shot, and embed each tracklet's
  # representative frames in-process the moment the tracklet closes.
  #
  # Memory stays bounded: each tracklet keeps only its top-K frames (Tracker), and
  # a tracklet is embedded and dropped as soon as it's reaped — so we never hold
  # more than the handful of currently-active tracklets' frames, regardless of how
  # long a shot runs. Nothing is staged to disk and no full frames land in
  # ActiveStorage. RecognizeService runs afterward.
  class TrackService
    SAMPLE_FPS = 5.0
    MIN_TRACKLET_SECONDS = 0.3

    def self.call(video, fps: SAMPLE_FPS, width: FrameExtractor::DEFAULT_WIDTH)
      path = video.ffmpeg_input
      shots = SceneDetector.detect(path: path, duration: video.duration)

      # Idempotent re-tracking: drop any prior tracklets (and their embeddings).
      video.tracklets.destroy_all

      current_shot = nil
      tracker = nil

      FrameExtractor.extract_stream(path: path, fps: fps, width: width) do |t_ms, jpeg|
        next unless FrameExtractor.jpeg?(jpeg)

        shot = shot_for(shots, t_ms)
        if shot != current_shot
          embed_tracklets(video: video, shot: current_shot, tracklets: tracker&.finalize)
          current_shot = shot
          tracker = Tracker.new
        end

        reaped = tracker.ingest(t: t_ms / 1000.0, detections: ScrfdDetector.detect(jpeg), jpeg: jpeg)
        embed_tracklets(video: video, shot: shot, tracklets: reaped)
      end
      embed_tracklets(video: video, shot: current_shot, tracklets: tracker&.finalize)

      video.tracklets.count
    end

    def self.embed_tracklets(video:, shot:, tracklets:)
      return if shot.nil? || tracklets.nil?

      tracklets.each do |tracklet|
        next if tracklet.duration_s < MIN_TRACKLET_SECONDS

        persist(video: video, shot: shot, tracklet: tracklet)
      end
    end

    def self.persist(video:, shot:, tracklet:)
      return if tracklet.reps.empty?

      record = video.tracklets.create!(
        shot_start_ms: (shot.start_s * 1000).to_i,
        shot_end_ms:   (shot.end_s * 1000).to_i,
        start_ms:      (tracklet.first_time * 1000).to_i,
        end_ms:        (tracklet.last_time * 1000).to_i
      )

      tracklet.reps.each do |rep|
        embed(tracklet: record, jpeg: rep[:jpeg], t_ms: (rep[:t] * 1000).round, box: rep[:box])
      end
    end

    # Align the frame using the landmarks captured at detection time, run ArcFace
    # in-process, and store the embedding plus a cropped face thumbnail.
    def self.embed(tracklet:, jpeg:, t_ms:, box:)
      return if box.landmarks.blank?

      embedding = tracklet.face_embeddings.create!(
        embedding:       ArcFaceEmbedder.embed(jpeg, box.landmarks),
        source_frame_ms: t_ms,
        quality_score:   box.score,
        bbox_x1: box.x1, bbox_y1: box.y1, bbox_x2: box.x2, bbox_y2: box.y2
      )
      attach_crop(embedding, box, jpeg)
    end

    def self.attach_crop(embedding, box, jpeg)
      img = Vips::Image.new_from_buffer(jpeg, "")
      x = box.x1.floor.clamp(0, img.width - 1)
      y = box.y1.floor.clamp(0, img.height - 1)
      w = box.width.ceil.clamp(1, img.width - x)
      h = box.height.ceil.clamp(1, img.height - y)
      crop = img.crop(x, y, w, h).jpegsave_buffer(Q: 85)

      embedding.crop.attach(
        io: StringIO.new(crop), filename: "face_#{embedding.id}.jpg", content_type: "image/jpeg"
      )
    rescue Vips::Error => e
      Rails.logger.warn("face crop failed for embedding #{embedding.id}: #{e.message}")
    end

    # Which shot contains this timestamp. Shots cover [0, duration]; clamp anything
    # past the last boundary to the final shot.
    def self.shot_for(shots, t_ms)
      t = t_ms / 1000.0
      shots.find { |s| t >= s.start_s && t < s.end_s } || shots.last
    end
  end
end
