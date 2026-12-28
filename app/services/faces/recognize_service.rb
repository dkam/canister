module Faces
  # Recognition pass: assign unassigned tracklets to Persons via kNN over the
  # whole embedding pool. Run right after detection and, later, nightly to pick
  # up tracklets that deferred because their neighbours didn't exist yet.
  class RecognizeService
    def self.call(scope: Tracklet.where(person_id: nil))
      scope.includes(:face_embeddings).find_each do |tracklet|
        embeddings = tracklet.face_embeddings.map(&:embedding)
        next if embeddings.empty?

        person = RecognitionService.assign(tracklet, embeddings)
        next unless person

        tracklet.update!(person: person)
        ensure_thumbnail(person, tracklet)
      end
    end

    # Give an auto-person a face image from its strongest cropped embedding.
    def self.ensure_thumbnail(person, tracklet)
      return if person.image.attached?

      best = tracklet.face_embeddings
                     .select { |e| e.crop.attached? }
                     .max_by { |e| e.quality_score.to_f }
      return unless best

      # Independent copy, not best.crop.blob — a shared blob would be purged if the
      # source embedding is ever destroyed, dangling the person's image.
      person.image.attach(
        io: StringIO.new(best.crop.download),
        filename: "person_#{person.id}.jpg",
        content_type: "image/jpeg"
      )
    end
  end
end
