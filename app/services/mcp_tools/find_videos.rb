class McpTools::FindVideos < McpTools::Base
  tool_name "find_videos"
  reads "Find videos", "Finds videos by words in their title, description or path. Use video_details with an id from here to see more.",
    query: {type: "string", minLength: 1, maxLength: 200, description: "Words to look for. All of them have to match.", required: true},
    limit: {type: "integer", minimum: 1, maximum: 50, description: "How many to list. 20 if left out."}

  def answer(query:, limit: 20)
    found = Video.full_search(query)
    {total: found.count, videos: found.includes(:library, season: :show).order(created_at: :desc).limit(limit).map { |video|
      {id: video.id, title: video.full_title, type: video.kind_name, library: video.library&.name, path: video.path, video_codec: video.video_codec,
       duration_seconds: video.duration, added: video.created_at}.compact
    }}
  end
end
