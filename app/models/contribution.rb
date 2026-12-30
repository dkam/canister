# Someone's part in a video. Its kind says what they did, and is empty until somebody says.
# Someone who did several things in one video has a row for each.
class Contribution < ApplicationRecord
  belongs_to :person
  belongs_to :video

  enum :kind, {actor: "actor", director: "director", musician: "musician"}, prefix: true

  # Makes these the only things the person did in the video. With none, they're just in it.
  def self.set_kinds(kinds, person:, video:)
    wanted = self.kinds.keys & kinds.map(&:to_s)
    wanted = [nil] if wanted.empty?

    transaction do
      existing = where(person: person, video: video).to_a
      existing.each { |contribution| contribution.destroy! unless wanted.include?(contribution.kind) }
      (wanted - existing.map(&:kind)).each { |kind| create!(person: person, video: video, kind: kind) }
    end
  end
end
