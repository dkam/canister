require "numo/narray"

module Faces
  # Suggests which strangers in different videos are the same person. Only a suggestion:
  # somebody has to say so.
  class Lookalikes
    LIMIT = 3

    # The strangers most like each of these, by the id of each
    def self.call(strangers)
      groups = FaceGroup.pluck(:id, :stranger_id, :video_id)
      typical = typical_faces
      groups.select! { |id, _, _| typical.key?(id) }
      return {} if groups.empty?

      everyone = Numo::SFloat.from_binary(groups.map { |id, _, _| typical[id] }.join, [groups.size, typical.values.first.bytesize / 4])
      videos = groups.group_by(&:second).transform_values { |theirs| theirs.map(&:last) }
      wanted = strangers.map(&:id)

      likely = wanted.to_h { |id| [id, Hash.new(0.0)] }
      groups.each_with_index do |(_, stranger_id, _), i|
        next unless (found = likely[stranger_id])

        everyone.dot(everyone[i, true]).to_a.each_with_index do |similarity, j|
          other = groups[j].second
          # Two people in one video were told apart when it was looked through
          next if similarity < Similarity::STRONG || videos[stranger_id].intersect?(videos[other])

          found[other] = [found[other], similarity].max
        end
      end

      closest = likely.transform_values { |found| found.max_by(LIMIT, &:last).map(&:first) }
      records = Stranger.with_faces.where(id: closest.values.flatten.uniq).index_by(&:id)
      closest.transform_values { |ids| ids.filter_map { |id| records[id] } }
    end

    # The average face of each group, as the bytes of its embedding. Averages are steadier
    # than single faces, which matters when everyone is compared with everyone.
    def self.typical_faces
      # The new column name makes Rails return the stored bytes, as in Matcher
      Face.where.not(face_group_id: nil).pluck(:face_group_id, Arel.sql("embedding AS vector"))
        .group_by(&:first).transform_values do |faces|
          average = Numo::SFloat.from_binary(faces.map(&:last).join, [faces.size, faces.first.last.bytesize / 4]).mean(0)
          (average / Math.sqrt((average**2).sum)).to_binary
        end
    end
    private_class_method :typical_faces
  end
end
