module Faces
  # Assign a tracklet to a Person via kNN over the stored embedding pool.
  # Mirrors Immich's logic: a tracklet joins a person when >= MIN_NEIGHBOURS
  # similar embeddings already exist within MAX_DISTANCE. Otherwise it sits
  # unassigned and gets retried by the nightly re-cluster job.
  #
  # Defaults lifted from Immich:
  #   server/src/config.ts:272-278  (minFaces=3, maxDistance=0.5)
  class RecognitionService
    MAX_DISTANCE   = 0.5   # cosine distance
    MIN_NEIGHBOURS = 3

    # tracklet_embeddings: Array<Array<Float>>  (1..5 vectors per tracklet)
    # Returns the matched Person, a newly-created Person, or nil if deferred.
    def self.assign(tracklet, tracklet_embeddings)
      neighbours = tracklet_embeddings.flat_map { |e| FaceEmbedding.nearest(e, max_distance: MAX_DISTANCE) }
      person_votes = neighbours.group_by(&:person_id).transform_values(&:size)
      person_votes.delete(nil)

      best_person_id, count = person_votes.max_by { |_, n| n }
      return Person.find(best_person_id) if best_person_id && count >= MIN_NEIGHBOURS

      # Form a new Person only if the tracklet itself has enough internal evidence
      # OR enough loose neighbours exist that just weren't grouped yet.
      return nil if (tracklet_embeddings.size + neighbours.size) < MIN_NEIGHBOURS

      Person.create!(name: nil, source: :auto, kind: :person, skip_image_validation: true)
    end
  end
end
