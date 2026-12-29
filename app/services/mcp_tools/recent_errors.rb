class McpTools::RecentErrors < McpTools::Base
  tool_name "recent_errors"
  reads "Recent errors", "Errors from the web server and the job worker, the latest first. The same error in the same place is listed once, with how many times it happened.",
    hours: {type: "integer", minimum: 1, maximum: 720, description: "How far back to look. 24 if left out."},
    limit: {type: "integer", minimum: 1, maximum: 50, description: "How many to list. 20 if left out."}

  def answer(hours: 24, limit: 20)
    errors = ErrorReport.where(last_seen_at: hours.hours.ago..)
    {total: errors.count, errors: errors.includes(:media_item).order(last_seen_at: :desc).limit(limit).map { |error| report(error) }}
  end
end
