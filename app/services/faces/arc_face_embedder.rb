require "onnxruntime"
require "numo/narray"
require "vips"

module Faces
  # In-process face embedding using the ArcFace model from insightface's buffalo_l
  # pack (w600k_r50) — the recognition half of what immich-ml ran. Aligns a face
  # to the canonical 112x112 via its 5 landmarks (norm_crop), then returns the
  # raw 512-d embedding. Cosine distance (RecognitionService) is scale-invariant,
  # so we keep the embedding un-normalized, matching immich.
  class ArcFaceEmbedder
    INPUT = 112

    # insightface's canonical 5-point reference for a 112x112 aligned face.
    REFERENCE = [
      [38.2946, 51.6963],
      [73.5318, 51.5014],
      [56.0252, 71.7366],
      [41.5493, 92.3655],
      [70.7299, 92.2041]
    ].freeze

    SESSION_MUTEX = Mutex.new

    class << self
      def warm! = session

      # landmarks: [[x,y] * 5] in the source image's pixel coords.
      def embed(jpeg_bytes, landmarks)
        img = Vips::Image.new_from_buffer(jpeg_bytes, "")
        img = img.flatten if img.has_alpha?
        img = img[0..2] if img.bands > 3

        aligned = norm_crop(img, landmarks)
        out = session.run(nil, { input_name => preprocess(aligned) }, output_type: :numo)
        out.first.flatten.to_a
      end

      private

      # Warp the source face onto the 112x112 reference using a 2D similarity
      # transform (rotation + uniform scale + translation) estimated from the 5
      # landmark correspondences. Closed-form least squares — equivalent to
      # skimage SimilarityTransform / insightface norm_crop, no SVD needed.
      def norm_crop(img, landmarks)
        a, b, tx, c, d, ty = similarity_transform(landmarks, REFERENCE)
        img.affine(
          [a, b, c, d],
          odx: tx, ody: ty,
          oarea: [0, 0, INPUT, INPUT],
          interpolate: Vips::Interpolate.new("bilinear"),
          background: [0, 0, 0]
        )
      end

      # Returns the 2x3 forward map src->dst as [a, b, tx, c, d, ty]:
      #   dst_x = a*src_x + b*src_y + tx
      #   dst_y = c*src_x + d*src_y + ty
      def similarity_transform(src, dst)
        n = src.size
        sx = src.sum { |p| p[0] } / n
        sy = src.sum { |p| p[1] } / n
        dx = dst.sum { |p| p[0] } / n
        dy = dst.sum { |p| p[1] } / n

        cc = dd = norm = 0.0
        src.each_with_index do |(spx, spy), i|
          sdx = spx - sx
          sdy = spy - sy
          ddx = dst[i][0] - dx
          ddy = dst[i][1] - dy
          cc   += sdx * ddx + sdy * ddy
          dd   += sdx * ddy - sdy * ddx
          norm += sdx * sdx + sdy * sdy
        end

        scale = Math.sqrt(cc * cc + dd * dd) / norm
        hyp   = Math.sqrt(cc * cc + dd * dd)
        cos   = cc / hyp
        sin   = dd / hyp
        a =  scale * cos
        b = -scale * sin
        c =  scale * sin
        d =  scale * cos
        [a, b, dx - (a * sx + b * sy), c, d, dy - (c * sx + d * sy)]
      end

      # ArcFace blobFromImage: (px - 127.5) / 127.5, RGB, NCHW.
      def preprocess(aligned)
        hwc = Numo::UInt8.from_binary(aligned.write_to_memory).reshape(INPUT, INPUT, 3)
        chw = hwc.transpose(2, 0, 1)
        blob = (chw.cast_to(Numo::SFloat) - 127.5) / 127.5
        blob.reshape(1, 3, INPUT, INPUT)
      end

      def session
        return @session if @session

        SESSION_MUTEX.synchronize { @session ||= OnnxRuntime::InferenceSession.new(model_path) }
      end

      def input_name
        @input_name ||= session.inputs.first[:name]
      end

      def model_path
        path = ENV.fetch("FACE_RECOGNITION_MODEL") { Rails.root.join("vendor/models/w600k_r50.onnx").to_s }
        raise "ArcFace model not found at #{path}" unless File.exist?(path)

        path
      end
    end
  end
end
