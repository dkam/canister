# A face seen in one frame of a video. With a person it's one of the faces they
# are recognised by. Without one it's waiting to be named, or to be thrown away.
class Face < ApplicationRecord
  # Little-endian 32-bit floats, the layout Numo::SFloat reads
  module Vector
    def self.dump(vector) = vector&.pack("e*")
    def self.load(bytes) = bytes&.unpack("e*")
  end

  belongs_to :video
  belongs_to :person, optional: true
  belongs_to :face_group, optional: true

  has_one_attached :crop

  serialize :embedding, coder: Vector

  scope :named, -> { where.not(person_id: nil) }
  # Found in a paused frame and never named
  scope :leftover, -> { where(person_id: nil, face_group_id: nil) }

  # How clearly it can be seen
  def quality = score.to_f * width * height

  def self.create_from!(found, **attributes)
    face = create!(
      at_ms: found.at_ms, score: found.score, embedding: found.embedding,
      x: found.x, y: found.y, width: found.width, height: found.height, **attributes
    )
    face.crop.attach(io: StringIO.new(found.crop), filename: "face_#{face.id}.jpg", content_type: "image/jpeg")
    face
  end
end
