# What Claude can ask through /mcp. Nothing here may change anything. See McpController.
module McpTools
  # The message is meant for Claude
  class Error < StandardError; end

  # In the order they're listed
  def self.all = [Status, Libraries, Jobs, Activity, RecentErrors, FindVideos, VideoDetails, FindPeople, PersonDetails]
end
