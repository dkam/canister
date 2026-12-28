module Faces
  # Looks through a video for the people who appear in it, and saves each one who
  # isn't known to be in it yet as a FaceGroup to ask about.
  #
  # Reads full-size frames from evenly spaced moments. The sprite sheet covers the
  # same moments faster, but its faces are often under 20 pixels wide, which mixes
  # people up.
  class CastCheck
    MAX_FRAMES = 81
    FRAMES_AT_ONCE = 3
    # Someone seen once or twice is mostly a passer-by, or a blurry repeat of
    # someone else. Short videos have too few frames to ask for a third sighting.
    MIN_APPEARANCES = 3
    MIN_APPEARANCES_SHORT = 2
    SHORT_VIDEO = 30 # seconds
    MAX_GROUPS = 8
    FACES_KEPT = 5

    def initialize(video)
      @video = video
    end

    def call
      groups = Grouper.call(find_faces)
        .select { |group| group.size >= min_appearances }
        .reject { |group| already_in_video?(group) }
        .first(MAX_GROUPS)

      FaceGroup.transaction do
        @video.face_groups.destroy_all
        groups.each { |group| save(group) }
      end
    end

    # The middle of each of a set of equal slices, in seconds
    def moments
      duration = @video.duration.to_f
      count = duration.ceil.clamp(1, MAX_FRAMES)
      Array.new(count) { |i| ((i + 0.5) * duration / count).round(3) }
    end

    private

    def min_appearances
      @video.duration.to_f < SHORT_VIDEO ? MIN_APPEARANCES_SHORT : MIN_APPEARANCES
    end

    def find_faces
      input = @video.ffmpeg_input
      failures = 0
      faces = moments.each_slice(FRAMES_AT_ONCE).flat_map do |slice|
        frames = slice.map { |at| Thread.new { [at, grab(input, at)] } }.map(&:value)
        frames.flat_map do |at, jpeg|
          failures += 1 if jpeg.nil?
          jpeg ? FrameScan.faces_in(jpeg, at: at) : []
        end
      end
      # A few unreadable frames are normal, but none at all means the file is
      raise FrameScan::FrameUnavailable, "Couldn't read any frames" if failures == moments.size

      faces
    end

    def grab(input, at)
      FrameScan.grab(input, at: at)
    rescue FrameScan::FrameUnavailable
      nil
    end

    def already_in_video?(group)
      match = Matcher.call(Similarity.average(group.map(&:embedding)), limit: 1).first
      match&.strong? && @video.person_ids.include?(match.person.id)
    end

    def save(group)
      record = @video.face_groups.create!(appearances: group.size)
      typical = Similarity.average(group.map(&:embedding))
      # Leave out the odd ones, then prefer the clearest
      likely = group.max_by((group.size * 0.75).ceil) { |face| Similarity.between(face.embedding, typical) }
      likely.max_by(FACES_KEPT, &:quality).each { |face| Face.create_from!(face, video: @video, face_group: record) }
    end
  end
end
