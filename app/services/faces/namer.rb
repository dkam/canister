module Faces
  # Records whose faces these are: they become faces the person is recognised by,
  # and the person is added to the video.
  class Namer
    # Several people go by the name, so somebody has to say which of them it is
    class Ambiguous < StandardError
      attr_reader :name, :people

      def initialize(name, people)
        @name = name
        @people = people
        super("#{people.size} people are called #{name}")
      end
    end

    # The person for a form's person_id, a new one for its new_name, or whoever goes by
    # its name. A name nobody has yet makes a new person.
    def self.person_from(person_id: nil, new_name: nil, name: nil)
      return Person.find(person_id) if person_id.present?

      if new_name.blank?
        name = name.to_s.squish
        return if name.blank?

        people = Person.called(name).order(:created_at).to_a
        raise Ambiguous.new(name, people) if people.many?
        return people.first if people.any?
      end

      Person.create!(name: new_name.presence || name)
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
      person.picture_from(best) if best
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
