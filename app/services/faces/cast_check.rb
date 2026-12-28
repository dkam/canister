module Faces
  # Looks through a video for the people who appear in it, and saves each one who
  # isn't known to be in it yet as a FaceGroup to ask about. Asks as it goes: on a
  # slow connection, reading every frame can take ten minutes.
  #
  # Reads full-size frames from evenly spaced moments. The sprite sheet covers the
  # same moments faster, but its faces are often under 20 pixels wide, which mixes
  # people up.
  class CastCheck
    MAX_FRAMES = 81
    FRAMES_AT_ONCE = 3
    # How many passes through the whole video the frames are read in, so the people
    # who matter most turn up early
    PASSES = 9
    # Regroup the faces after this many more frames
    FRAMES_PER_GROUPING = 9
    # If none of the first frames can be read, the rest won't be either
    GIVE_UP_AFTER = 9
    # Someone seen once or twice is mostly a passer-by, or a blurry repeat of
    # someone else. Short videos have too few frames to ask for a third sighting.
    MIN_APPEARANCES = 3
    MIN_APPEARANCES_SHORT = 2
    SHORT_VIDEO = 30 # seconds
    MAX_GROUPS = 8
    FACES_KEPT = 5

    def initialize(video)
      @video = video
      # The faces behind each FaceGroup this check has asked about, by its id
      @asked = {}
    end

    def call
      input = @video.ffmpeg_input
      faces = []
      looked = readable = 0

      reading_order.each_slice(FRAMES_AT_ONCE) do |slice|
        frames = slice.map { |at| Thread.new { [at, grab(input, at)] } }.map(&:value).select(&:last)
        looked += slice.size
        readable += frames.size
        finished = looked == moments.size
        # A few unreadable frames are normal, but none at all means the file is
        raise FrameScan::FrameUnavailable, "Couldn't read any frames" if readable.zero? && (finished || looked >= GIVE_UP_AFTER)

        faces.concat(frames.flat_map { |at, jpeg| FrameScan.faces_in(jpeg, at: at) })
        ask_about(Grouper.call(faces)) if finished || (looked % FRAMES_PER_GROUPING).zero?
        @video.cast_check_reached(looked)
      end
    end

    # The middle of each of a set of equal slices, in seconds
    def moments
      @moments ||= begin
        duration = @video.duration.to_f
        count = duration.ceil.clamp(1, MAX_FRAMES)
        Array.new(count) { |i| ((i + 0.5) * duration / count).round(3) }
      end
    end

    private

    def reading_order
      moments.each_with_index.sort_by { |_, i| [i % PASSES, i] }.map(&:first)
    end

    def min_appearances
      @video.duration.to_f < SHORT_VIDEO ? MIN_APPEARANCES_SHORT : MIN_APPEARANCES
    end

    def grab(input, at)
      FrameScan.grab(input, at: at)
    rescue FrameScan::FrameUnavailable
      nil
    end

    # Makes the open questions match the people found so far. A question that still
    # applies keeps its place on the page, as someone may be answering it.
    def ask_about(groups)
      @video.people.reset
      open_ids = @video.face_groups.ids
      wanted = groups.select { |group| group.size >= min_appearances }
        .map { |group| [group, asked_as(group)] }
        .reject { |group, ids| (ids - open_ids).any? || already_in_video?(group) }
        .first(MAX_GROUPS)

      kept = wanted.map { |group, ids| ids.any? ? add_sightings(ids.first, group) : ask(group) }
      @video.face_groups.where(id: open_ids - kept).find_each do |record|
        # Closed here, not answered, so it mustn't stop anyone being asked about
        @asked.delete(record.id)
        record.destroy!
        record.broadcast_remove_to @video
      end
    end

    # The questions already asked about this person: those with most of their faces
    # here. One that is no longer open has been answered or skipped.
    def asked_as(group)
      members = group.to_set.compare_by_identity
      @asked.filter_map { |id, faces| id if faces.count { |face| members.include?(face) } * 2 > faces.size }
    end

    def already_in_video?(group)
      match = Matcher.call(Similarity.average(group.map(&:embedding)), limit: 1).first
      match&.strong? && @video.person_ids.include?(match.person.id)
    end

    def ask(group)
      record = FaceGroup.transaction do
        @video.face_groups.create!(appearances: group.size).tap { |created| save_faces(created, group) }
      end
      @asked[record.id] = group
      record.broadcast_append_to @video, target: "cast-check-questions", partial: "face_groups/question", locals: {group: record}
      record.id
    end

    def add_sightings(id, group)
      grew = group.size > @asked[id].size
      @asked[id] = group
      # Gone if it was answered a moment ago
      record = FaceGroup.find_by(id: id) if grew
      if record
        record.update!(appearances: group.size)
        save_faces(record, group)
        record.broadcast_replace_to @video, target: [record, :faces], partial: "face_groups/faces", locals: {group: record}
      end
      id
    end

    # Saves the faces that show this person best, on top of any saved already
    def save_faces(record, group)
      typical = Similarity.average(group.map(&:embedding))
      # Leave out the odd ones, then prefer the clearest
      likely = group.max_by((group.size * 0.75).ceil) { |face| Similarity.between(face.embedding, typical) }
      saved_at = record.faces.pluck(:at_ms)
      likely.reject { |face| saved_at.include?(face.at_ms) }
        .max_by([FACES_KEPT - saved_at.size, 0].max, &:quality)
        .each { |face| Face.create_from!(face, video: @video, face_group: record) }
      record.faces.reset
    end
  end
end
