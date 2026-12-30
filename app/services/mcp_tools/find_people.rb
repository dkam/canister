class McpTools::FindPeople < McpTools::Base
  tool_name "find_people"
  reads "Find people", "Finds people by words in any of their names, or in the note that tells namesakes apart. Someone called exactly that comes first. Use person_details with an id from here to see more.",
    query: {type: "string", minLength: 1, maxLength: 200, description: "Words to look for. All of them have to match.", required: true},
    limit: {type: "integer", minimum: 1, maximum: 50, description: "How many to list. 20 if left out."}

  def answer(query:, limit: 20)
    # Every named person matches a blank search
    raise McpTools::Error, "Give at least one word to look for." if query.blank?

    found = Person.matching(query)
    people = found.includes(:aliases).limit(limit).to_a
    videos = Contribution.where(person_id: people.map(&:id)).group(:person_id).distinct.count(:video_id)
    {total: found.count, people: people.map { |person|
      {**name_of(person), kind: person.kind, aliases: person.aliases.map(&:name), videos: videos.fetch(person.id, 0)}
    }}
  end
end
