# Says how many faces are saved, and never gives a picture or an embedding of one
class McpTools::PersonDetails < McpTools::Base
  tool_name "person_details"
  reads "A person", "Everything on one person's page but the pictures: their names, the videos they're in and what they did in each, how many of their faces are saved, and the groups they belong to, or the members if they are a group.",
    person: {type: "string", minLength: 1, maxLength: 500, description: "The person's id, or the address of their page in Canister.", required: true},
    limit: {type: "integer", minimum: 1, maximum: 200, description: "How many videos to list, the latest added first. 50 if left out."}

  ID_IN_ADDRESS = %r{/people/([0-9a-z]+)}

  def answer(person:, limit: 50)
    person = Person.find_by(id: person[ID_IN_ADDRESS, 1] || person.strip)
    raise McpTools::Error, "There's no person with that id. find_people can look for them by name." unless person

    {
      **name_of(person), kind: person.kind, aliases: person.aliases.map(&:name), favorite: person.favorite, added: person.created_at,
      has_picture: person.image.attached?, saved_faces: person.faces.count, markers: person.video_markers.count,
      groups: person.groups.order(:name).map { |group| name_of(group) }.presence,
      members: person.members.order(:name).map { |member| name_of(member) }.presence,
      total_videos: person.videos.count, videos: videos_of(person, limit)
    }.compact
  end

  private

  def videos_of(person, limit)
    videos = person.videos.includes(:library, season: :show).order(created_at: :desc).limit(limit).to_a
    contributions = person.contributions.where(video_id: videos.map(&:id)).group_by(&:video_id)
    videos.map do |video|
      {id: video.id, title: video.full_title, library: video.library&.name, contributions: kinds_of(contributions.fetch(video.id, []))}.compact
    end
  end
end
