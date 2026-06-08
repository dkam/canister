module Faces
  # Quality scoring for representative-frame selection.
  # Keep at most MAX_PER_TRACKLET frames per tracklet, ranked by detection score
  # biased toward larger (closer/sharper) faces. The Tracker applies this online as
  # frames stream in, so only the current top-K JPEGs per tracklet stay in memory.
  # Storing a small bag of vectors per tracklet handles pose/lighting variation
  # downstream.
  class RepresentativeSelector
    MAX_PER_TRACKLET = 5

    def self.quality(det)
      area = det.width * det.height
      det.score * Math.sqrt(area)
    end
  end
end
