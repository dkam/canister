# A tool is a class with an #answer, which returns a hash. It's sent as JSON, after
# SafeText has been over all of it.
class McpTools::Base < MCP::Tool
  def self.reads(title, description, **properties)
    required = properties.filter_map { |name, property| name.to_s if property.delete(:required) }
    schema = {type: "object", properties: properties, additionalProperties: false}
    schema[:required] = required if required.any?

    title title
    description description
    input_schema schema
    annotations(title: title, read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)
  end

  def self.call(server_context: nil, **arguments)
    respond(new.answer(**arguments))
  rescue McpTools::Error => e
    respond({error: e.message}, error: true)
  rescue => e
    Rails.error.report(e, handled: true, severity: :error)
    respond({error: "Canister failed to answer: #{e.class} - #{e.message}"}, error: true)
  end

  def self.respond(answer, error: false)
    json = JSON.generate(SafeText.new.clean(answer, limit: ErrorReport::MESSAGE_LIMIT))
    MCP::Tool::Response.new([{type: "text", text: json}], error: error)
  end
  private_class_method :respond

  private

  def scan_of(library)
    return unless (scan = library.latest_scan)

    state = scan.interrupted? ? "interrupted" : scan.status
    {state: state, files_done: scan.done, files_total: scan.total, started: scan.created_at, last_progress: scan.updated_at}
  end

  def name_of(person) = {id: person.id, name: person.display_name, note: person.note}.compact

  # What someone did in a video. Empty if nobody has said.
  def kinds_of(contributions) = Contribution.kinds.keys & contributions.map(&:kind)

  def report(error)
    {error: error.error_class, message: error.message, in: error.source, line: error.location, about: error.context.presence,
     times: error.occurrences, first: error.created_at, last: error.last_seen_at,
     video: ({id: error.media_item_id, title: error.media_item.display_title} if error.media_item)}.compact
  end
end
