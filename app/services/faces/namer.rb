module Faces
  # Records whose faces these are: they become faces the person is recognised by,
  # and the person is added to the video.
  class Namer
    # The person for a form's person_id, or its name. A name already in use means
    # that person, so typing it out doesn't make a second one.
    def self.person_from(person_id: nil, name: nil)
      return Person.find(person_id) if person_id.present?

      name = name.to_s.squish
      return if name.blank?

      Person.where("LOWER(name) = ?", name.downcase).order(:created_at).first ||
        Person.create!(name: name, skip_image_validation: true)
    end

    def self.call(faces, person:, video:)
      faces = faces.to_a
      group_ids = faces.filter_map(&:face_group_id).uniq

      Face.transaction do
        faces.each { |face| face.update!(person: person, face_group: nil) }
        FaceGroup.where(id: group_ids).destroy_all
        video.people << person unless video.person_ids.include?(person.id)
      end

      add_image(person, faces)
      drop_answered_groups(video, person)
    end

    def self.add_image(person, faces)
      return if person.image.attached?

      best = faces.select { |face| face.crop.attached? }.max_by { |face| face.score.to_f * face.width * face.height }
      return unless best

      # A copy, so the person keeps their image if the face is removed
      person.image.attach(io: StringIO.new(best.crop.download), filename: "person_#{person.id}.jpg", content_type: "image/jpeg")
    end
    private_class_method :add_image

    # One person can be split across groups. Don't ask about the rest of them.
    def self.drop_answered_groups(video, person)
      video.face_groups.includes(:faces).each do |group|
        match = Matcher.call(group.embedding, limit: 1).first
        group.destroy! if match&.strong? && match.person == person
      end
    end
    private_class_method :drop_answered_groups
  end
end
