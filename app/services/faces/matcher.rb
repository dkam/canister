module Faces
  # Suggests which of the people you've named a face belongs to
  class Matcher
    Match = Struct.new(:person, :similarity) do
      def strong? = similarity >= Similarity::STRONG
    end

    # Best match first
    def self.call(embedding, limit: 4)
      vector = Face.connection.quote(ActiveModel::Type::Binary::Data.new(Face::Vector.dump(embedding)))
      distances = Face.named.group(:person_id).minimum(Arel.sql("vec_distance_cosine(faces.embedding, #{vector})"))

      closest = distances.transform_values { |distance| 1 - distance }
        .select { |_, similarity| similarity >= Similarity::POSSIBLE }
        .max_by(limit) { |_, similarity| similarity }
      people = Person.where(id: closest.map(&:first)).with_attached_image.index_by(&:id)
      closest.filter_map { |id, similarity| Match.new(people[id], similarity) if people[id] }
    end
  end
end
