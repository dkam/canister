module Faces
  # A single detected face in a frame: bounding box, confidence, and the 5 facial
  # landmarks used to align the face for embedding. Pixel coords in the source
  # frame's space.
  Detection = Struct.new(:x1, :y1, :x2, :y2, :score, :landmarks, keyword_init: true) do
    def width  = x2 - x1
    def height = y2 - y1
  end
end
