require "numo/narray"

module Faces
  # Suggests which of the people you've named a face belongs to
  class Matcher
    Match = Struct.new(:person, :similarity) do
      def strong? = similarity >= Similarity::STRONG
    end

    # Best match first
    def self.call(embedding, limit: 4)
      closest = similarities(embedding)
        .select { |_, similarity| similarity >= Similarity::POSSIBLE }
        .max_by(limit) { |_, similarity| similarity }
      people = Person.where(id: closest.map(&:first)).with_attached_image.index_by(&:id)
      closest.filter_map { |id, similarity| Match.new(people[id], similarity) if people[id] }
    end

    # How alike each named person's closest face is. The new column name makes Rails
    # return the stored bytes, as unpacking thousands of embeddings into Ruby arrays
    # takes ten times as long as comparing them.
    def self.similarities(embedding)
      person_ids, vectors = Face.named.pluck(:person_id, Arel.sql("embedding AS vector")).transpose
      return {} unless person_ids

      faces = Numo::SFloat.from_binary(vectors.join, [vectors.size, embedding.size])
      person_ids.zip(faces.dot(Numo::SFloat.cast(embedding)).to_a)
        .group_by(&:first).transform_values { |pairs| pairs.map(&:last).max }
    end
    private_class_method :similarities
  end
end
