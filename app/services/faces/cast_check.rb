module Faces
  # Looks through a video for the people who appear in it, and saves each one who
  # isn't known to be in it yet as a FaceGroup to ask about. Asks as it goes: on a
  # slow connection, reading every frame can take minutes.
  #
  # Reads full-size frames from evenly spaced moments. The sprite sheet covers the
  # same moments faster, but its faces are often under 20 pixels wide, which mixes
  # people up.
  class CastCheck
    # Few enough to read from a slow library one by one. Someone with a small part
    # can be missed.
    MAX_FRAMES = 81
    # Where frames are quick to read, a long video gets more
    MAX_QUICK_FRAMES = 162
    FRAMES_AT_ONCE = 3
    # The frames are read in passes through the whole video, so the people who matter
    # most turn up early
    FRAMES_PER_PASS = 9
    # Regroup the faces after this many more frames
    FRAMES_PER_GROUPING = 9
    # After this many unreadable frames in a row, the rest won't be readable either.
    # One pass goes through the whole video, so it isn't just a damaged stretch.
    GIVE_UP_AFTER = FRAMES_PER_PASS
    # Someone seen once or twice is mostly a passer-by, or a blurry repeat of
    # someone else. Short videos have too few frames to ask for a third sighting.
    MIN_APPEARANCES = 3
    MIN_APPEARANCES_SHORT = 2
    SHORT_VIDEO = 30 # seconds
    MAX_GROUPS = 8
    FACES_KEPT = 5

    def initialize(video)
      @video = video
      # The faces behind each FaceGroup this check has asked about, by its id. They're
      # in several groups if somebody combined them.
      @asked = {}
    end

    def call
      FrameSource.open(@video, moments) do |source|
        # Only opening the video shows whether its index can be used
        @moments = spaced_evenly(MAX_FRAMES) unless source.quick?
        look_through(source)
      end
    end

    # The middle of each of a set of equal slices, in seconds
    def moments
      @moments ||= spaced_evenly(FrameSource.quick?(@video) ? quick_frames : MAX_FRAMES)
    end

    private

    # More than MAX_FRAMES only if they can still all be keyframes
    def quick_frames
      (@video.duration.to_f / FrameSource::KEYFRAME_GAP).floor.clamp(MAX_FRAMES, MAX_QUICK_FRAMES)
    end

    def spaced_evenly(most)
      duration = @video.duration.to_f
      count = duration.ceil.clamp(1, most)
      Array.new(count) { |i| ((i + 0.5) * duration / count).round(3) }
    end

    def look_through(source)
      faces = []
      looked = readable = unreadable_in_a_row = 0

      reading_order.each_slice(FRAMES_AT_ONCE) do |slice|
        frames = slice.map { |at| Thread.new { source.read(at) } }.map(&:value).compact
        looked += slice.size
        readable += frames.size
        finished = looked == moments.size
        # A few unreadable frames are normal
        unreadable_in_a_row = frames.empty? ? unreadable_in_a_row + slice.size : 0
        give_up(readable) if unreadable_in_a_row >= GIVE_UP_AFTER || (finished && readable.zero?)

        faces.concat(frames.flat_map { |at, jpeg| FrameScan.faces_in(jpeg, at: at) })
        ask_about(Grouper.call(faces)) if finished || (looked % FRAMES_PER_GROUPING).zero?
        @video.cast_check_reached(looked)
      end
    end

    # Everyone seen so far has been asked about by now, because GIVE_UP_AFTER frames
    # is long enough for the faces to have been grouped since the last readable one.
    def give_up(readable)
      @video.cast_check_reached(readable)
      raise FrameScan::FrameUnavailable, "Couldn't read any more frames after #{readable}"
    end

    def reading_order
      passes = moments.size.ceildiv(FRAMES_PER_PASS)
      moments.each_with_index.sort_by { |_, i| [i % passes, i] }.map(&:first)
    end

    def min_appearances
      @video.duration.to_f < SHORT_VIDEO ? MIN_APPEARANCES_SHORT : MIN_APPEARANCES
    end

    # Makes the open questions match the people found so far. A question that still
    # applies keeps its place on the page, as someone may be answering it.
    def ask_about(groups)
      @video.people.reset
      questions = @video.face_groups.includes(:faces).to_a
      open_ids = questions.map(&:id)
      wanted = people_among(groups, questions.select(&:combined?))
        .select { |looks, _| looks.sum(&:size) >= min_appearances }
        .reject { |looks, ids| (ids - open_ids).any? || already_in_video?(looks.flatten(1)) }
        .first(MAX_GROUPS)

      kept = wanted.map { |looks, ids| ids.any? ? add_sightings(ids.first, looks) : ask(looks.first) }
      @video.face_groups.where(id: open_ids - kept).find_each do |record|
        # Somebody combined these, and a check can't put that back together
        next if record.combined?

        # Closed here, not answered, so it mustn't stop anyone being asked about
        @asked.delete(record.id)
        record.destroy!
        record.broadcast_remove_to @video
      end
    end

    # Puts groups together where somebody has said they're one person. Returns each
    # person's groups, or looks, with the questions already asked about them. The most
    # seen come first.
    def people_among(groups, combined)
      moved_to = combined.flat_map { |record| record.combined_from.map { |id| [id, record.id] } }.to_h
      combined_ids = combined.map(&:id)

      groups.map { |group| [group, asked_as(group).map { |id| moved_to.fetch(id, id) }.uniq] }
        .map { |group, ids| [group, ids.any? ? ids : [combined_like(group, combined)&.id].compact] }
        .group_by { |group, ids| (combined_ids & ids).first || group.object_id }
        .map { |id, found| [found.map(&:first), combined_ids.include?(id) ? [id] : found.first.last] }
        .sort_by { |looks, _| -looks.sum(&:size) }
    end

    # The questions already asked about this person: those with most of the faces of
    # one look here. One that is no longer open has been answered or skipped.
    def asked_as(group)
      members = group.to_set.compare_by_identity
      @asked.filter_map do |id, looks|
        id if looks.any? { |faces| faces.count { |face| members.include?(face) } * 2 > faces.size }
      end
    end

    # People combined before this check began are known only by their saved faces. Their
    # looks can have little in common, so each face is compared by itself.
    def combined_like(group, combined)
      typical = Similarity.average(group.map(&:embedding))
      record, likeness = combined
        .map { |other| [other, other.faces.map { |face| Similarity.between(face.embedding, typical) }.max.to_f] }
        .max_by(&:last)
      record if record && likeness >= Similarity::STRONG
    end

    def already_in_video?(group)
      match = Matcher.call(Similarity.average(group.map(&:embedding)), limit: 1).first
      match&.strong? && @video.person_ids.include?(match.person.id)
    end

    def ask(group)
      record = FaceGroup.transaction do
        @video.face_groups.create!(appearances: group.size).tap { |created| save_faces(created, group) }
      end
      @asked[record.id] = [group]
      record.broadcast_append_to @video, target: "cast-check-questions", partial: "face_groups/question", locals: {group: record}
      record.id
    end

    def add_sightings(id, looks)
      @asked[id] = looks
      faces = looks.flatten(1)
      # Gone if it was answered a moment ago
      record = FaceGroup.find_by(id: id)
      if record && faces.size > record.appearances
        record.update!(appearances: faces.size)
        save_faces(record, faces)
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
