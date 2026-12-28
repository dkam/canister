module Faces
  # Cosine similarity between face embeddings: 1 is identical, and two different
  # people are usually near 0. Every stored embedding has length 1, so the dot
  # product is enough.
  module Similarity
    # Judged on faces from full-size frames. The same person scores about 0.5
    # between two typical shots, and different people very rarely reach 0.45.
    STRONG = 0.5
    POSSIBLE = 0.3

    def self.between(a, b)
      sum = 0.0
      i = 0
      size = a.size
      while i < size
        sum += a[i] * b[i]
        i += 1
      end
      sum
    end

    def self.normalize(vector)
      length = Math.sqrt(vector.sum { |v| v * v })
      length.zero? ? vector : vector.map { |v| v / length }
    end

    def self.average(vectors)
      normalize(vectors.transpose.map { |values| values.sum / values.size })
    end
  end
end
