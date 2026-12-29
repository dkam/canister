# Stand-ins for faces, so tests don't need the models or a video file
module FaceTestHelper
  JPEG = Vips::Image.black(8, 8, bands: 3).jpegsave_buffer.freeze

  # A 512-number embedding pointing mostly along one axis. The same axis means the
  # same person, and a bigger wobble means a less certain match.
  def embedding(axis, wobble: 0.0, towards: axis + 100)
    vector = Array.new(512, 0.0)
    vector[axis] = 1.0
    vector[towards] = wobble
    Faces::Similarity.normalize(vector)
  end

  def found_face(axis, at: 1.0, size: 0.2, wobble: 0.0, towards: nil)
    axis, wobble, towards = axis if axis.is_a?(Array)
    towards ||= axis + 100
    Faces::FrameScan::Found.new(at_ms: (at * 1000).round, x: 0.1, y: 0.1, width: size, height: size,
      score: 0.9, embedding: embedding(axis, wobble: wobble, towards: towards), crop: JPEG)
  end

  def named_face(person, axis, video: videos(:video), crop: JPEG)
    found = found_face(axis)
    found.crop = crop
    Face.create_from!(found, video: video, person: person)
  end

  def group_of(video, axis, count: 2)
    group = video.face_groups.create!(appearances: count)
    count.times { |i| Face.create_from!(found_face(axis, at: i + 1.0), video: video, face_group: group) }
    group
  end

  def person_named(name) = Person.create!(name: name, skip_image_validation: true)

  # Swaps a class method for the length of a block
  def with_method(object, name, replacement)
    original = object.method(name)
    object.define_singleton_method(name, &replacement)
    yield
  ensure
    object.define_singleton_method(name, original)
  end
end
