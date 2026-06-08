require "onnxruntime"
require "numo/narray"
require "vips"

module Faces
  # In-process face detection using the SCRFD model from insightface's buffalo_l
  # pack (the same detector immich-ml runs): no container round-trip, no orjson
  # serialization. Returns boxes + scores + 5 landmarks; embedding is a separate
  # pass (ArcFaceEmbedder).
  #
  # Port of insightface's SCRFD.forward/detect: letterbox to 640x640, decode each
  # FPN stride (8/16/32) via anchor centers + distance2bbox, then NMS.
  class ScrfdDetector
    INPUT       = 640
    STRIDES     = [8, 16, 32].freeze
    NUM_ANCHORS = 2
    NMS_IOU     = 0.4

    SESSION_MUTEX = Mutex.new

    class << self
      # Preload the model so the first real detection doesn't pay the ~1.5s cold
      # load. Call from a SolidQueue after-fork hook — never before fork, as the
      # native ORT session must be created in the process that uses it.
      def warm! = session
      def detect(jpeg_bytes, min_score: 0.7)
        img = Vips::Image.new_from_buffer(jpeg_bytes, "")
        img = img.flatten if img.has_alpha?
        img = img[0..2] if img.bands > 3

        blob, det_scale = preprocess(img)
        outs = session.run(nil, { input_name => blob }, output_type: :numo)

        candidates = decode(outs, min_score)
        nms(candidates).map do |x1, y1, x2, y2, score, kps|
          Detection.new(
            x1: x1 / det_scale, y1: y1 / det_scale,
            x2: x2 / det_scale, y2: y2 / det_scale,
            score: score,
            landmarks: kps.map { |kx, ky| [kx / det_scale, ky / det_scale] }
          )
        end
      end

      private

      # Letterbox into a 640x640 top-left canvas (pad bottom/right with black),
      # then NCHW float32 normalized as (px - 127.5) / 128 in RGB — matching
      # insightface's blobFromImage(scale=1/128, mean=127.5, swapRB=true).
      def preprocess(img)
        det_scale = [INPUT.to_f / img.width, INPUT.to_f / img.height].min
        resized = img.resize(det_scale, kernel: :linear)
        canvas  = resized.embed(0, 0, INPUT, INPUT, extend: :black)

        hwc = Numo::UInt8.from_binary(canvas.write_to_memory).reshape(INPUT, INPUT, 3)
        chw = hwc.transpose(2, 0, 1)
        blob = (chw.cast_to(Numo::SFloat) - 127.5) / 128.0
        [blob.reshape(1, 3, INPUT, INPUT), det_scale]
      end

      # Group outputs by last-dim (1 = scores, 4 = bbox, 10 = kps) and pair them
      # per stride via row count, so we don't depend on the model's output
      # ordering. rows = (640/stride)^2 * NUM_ANCHORS. Returns candidates as
      # [x1, y1, x2, y2, score, [[kx,ky] * 5]] in the 640-space; detect() rescales.
      def decode(outs, min_score)
        scores_by_rows = {}
        bbox_by_rows   = {}
        kps_by_rows    = {}
        outs.each do |o|
          cols = o.shape[-1]
          rows = o.size / cols
          m = o.reshape(rows, cols)
          case cols
          when 1  then scores_by_rows[rows] = m
          when 4  then bbox_by_rows[rows]   = m
          when 10 then kps_by_rows[rows]    = m
          end
        end

        candidates = []
        scores_by_rows.each do |rows, scores|
          bbox = bbox_by_rows[rows] or next
          stride = stride_for(rows)
          centers = anchor_centers(stride)
          cx = centers[true, 0]
          cy = centers[true, 1]

          preds = bbox * stride
          x1 = cx - preds[true, 0]
          y1 = cy - preds[true, 1]
          x2 = cx + preds[true, 2]
          y2 = cy + preds[true, 3]
          sc = scores[true, 0]
          kp = kps_by_rows[rows] && (kps_by_rows[rows] * stride)

          sc.to_a.each_with_index do |s, i|
            next if s < min_score

            kps = (0...5).map { |j| [cx[i] + kp[i, 2 * j], cy[i] + kp[i, 2 * j + 1]] } if kp
            candidates << [x1[i], y1[i], x2[i], y2[i], s, kps || []]
          end
        end
        candidates
      end

      def stride_for(rows)
        side = Math.sqrt(rows / NUM_ANCHORS).round
        INPUT / side
      end

      # (x, y) grid centers scaled by stride, each repeated NUM_ANCHORS times,
      # row-major over (y, x) — matching insightface's anchor layout.
      def anchor_centers(stride)
        @anchor_centers ||= {}
        @anchor_centers[stride] ||= begin
          side = INPUT / stride
          rows = side * side * NUM_ANCHORS
          centers = Numo::SFloat.zeros(rows, 2)
          i = 0
          side.times do |y|
            side.times do |x|
              NUM_ANCHORS.times do
                centers[i, 0] = x * stride
                centers[i, 1] = y * stride
                i += 1
              end
            end
          end
          centers
        end
      end

      def nms(boxes)
        sorted = boxes.sort_by { |b| -b[4] }
        kept = []
        until sorted.empty?
          best = sorted.shift
          kept << best
          sorted.reject! { |b| iou(best, b) >= NMS_IOU }
        end
        kept
      end

      def iou(a, b)
        ix1 = [a[0], b[0]].max
        iy1 = [a[1], b[1]].max
        ix2 = [a[2], b[2]].min
        iy2 = [a[3], b[3]].min
        iw = ix2 - ix1
        ih = iy2 - iy1
        return 0.0 if iw <= 0 || ih <= 0

        inter = iw * ih
        area_a = (a[2] - a[0]) * (a[3] - a[1])
        area_b = (b[2] - b[0]) * (b[3] - b[1])
        inter / (area_a + area_b - inter)
      end

      # One session per worker process, shared across the queue's threads. ORT's
      # Run() is thread-safe, so the shared session is the warm cache; the mutex
      # only guards first-time construction against the racing worker threads.
      def session
        return @session if @session

        SESSION_MUTEX.synchronize { @session ||= OnnxRuntime::InferenceSession.new(model_path) }
      end

      def input_name
        @input_name ||= session.inputs.first[:name]
      end

      def model_path
        path = ENV.fetch("FACE_DETECTOR_MODEL") { Rails.root.join("vendor/models/scrfd_10g.onnx").to_s }
        raise "SCRFD model not found at #{path}" unless File.exist?(path)

        path
      end
    end
  end
end
