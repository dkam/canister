module Faces
  # Sorts faces into groups that look like the same person, by repeatedly joining
  # the two groups that are most alike on average.
  class Grouper
    # Lower joins different people, higher splits one person into several
    THRESHOLD = 0.35
    # Two faces in the same frame are two people, however alike they look
    SAME_FRAME = -1.0

    # faces: objects with #embedding and #at_ms. Returns an array of arrays.
    def self.call(faces)
      groups = faces.map { |face| [face] }
      # totals[i][j] is the summed similarity between every pair across i and j
      totals = faces.map do |a|
        faces.map { |b| a.at_ms == b.at_ms ? SAME_FRAME : Similarity.between(a.embedding, b.embedding) }
      end
      live = groups.each_index.to_a

      while (pair = most_alike(live, groups, totals))
        keep, gone = pair
        live.delete(gone)
        live.each do |other|
          totals[keep][other] += totals[gone][other]
          totals[other][keep] = totals[keep][other]
        end
        groups[keep] += groups[gone]
      end

      live.map { |i| groups[i] }.sort_by { |group| -group.size }
    end

    def self.most_alike(live, groups, totals)
      best = nil
      best_average = THRESHOLD
      live.each_with_index do |i, position|
        row = totals[i]
        size = groups[i].size
        live.drop(position + 1).each do |j|
          average = row[j] / (size * groups[j].size)
          next if average < best_average

          best_average = average
          best = [i, j]
        end
      end
      best
    end
    private_class_method :most_alike
  end
end
