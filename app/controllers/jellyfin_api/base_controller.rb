# What an app sends to be recognised is a token of its own, never a browser's cookie,
# so no other website can use these routes through somebody's browser.
class JellyfinApi::BaseController < ActionController::API
  before_action :require_device

  rescue_from(ActiveRecord::RecordNotFound) { head :not_found }

  private

  def require_device
    @device = Device.authenticate(token)
    return head :unauthorized unless @device

    @device.seen
  end

  def user = @device.user

  # Players can't always send headers, so the token may be in the address instead
  def token
    client["token"].presence || request.headers["X-Emby-Token"].presence || query["apikey"].presence || query["api_key"]
  end

  # What the app says about itself:
  #   Authorization: MediaBrowser Client="Rivulet", Device="Living Room", Token="…"
  def client
    @client ||= begin
      header = request.headers["Authorization"].presence || request.headers["X-Emby-Authorization"]
      header.to_s.scan(/(\w+)="([^"]*)"/).to_h { |name, value| [name.downcase, readable(value)] }
    end
  end

  # Some apps escape what they send. A header arrives as bytes with no encoding.
  def readable(value)
    URI::RFC2396_PARSER.unescape(value.dup).force_encoding(Encoding::UTF_8).scrub("").first(200)
  end

  # Jellyfin doesn't mind about capitals in names, and apps differ
  def query = @query ||= plain(joined(request.query_string))

  def body = @body ||= plain(request.request_parameters)

  # These can have a comma in them, so Jellyfin's separator for them is a bar
  NAMES = %w[genres tags officialratings studios].freeze

  # Apps send a list as one parameter with commas, or as the same parameter several
  # times, of which Rails would keep only the last
  def joined(query_string)
    Rack::Utils.parse_query(query_string).to_h do |name, value|
      [name, value.is_a?(Array) ? value.compact.join(NAMES.include?(name.downcase) ? "|" : ",") : value]
    end
  end

  def plain(params)
    params.select { |_, value| value.is_a?(String) || value.is_a?(Numeric) || value == true || value == false }
      .transform_keys(&:downcase)
  end

  def record_id = JellyfinApi::Guid.to_id(params[:id]) || raise(ActiveRecord::RecordNotFound)

  def presenter
    @presenter ||= JellyfinApi::Presenter.new(user: user, fields: query["fields"],
      images: query["enableimages"] != "false", user_data: query["enableuserdata"] != "false")
  end

  # The file that an app picked, out of the versions of an episode
  def version_of(video, source_id)
    video.versions.find { |version| version.id == JellyfinApi::Guid.to_id(source_id) } || video
  end

  # In the library that was asked about, if there was one
  # and far enough to include the page that was
  def continue_watching
    limit = start + (query["limit"].presence&.to_i&.clamp(1..100) || 24)
    ContinueWatching.new(user, videos: JellyfinApi::ItemQuery.new(query.slice("parentid"), user: user).videos, limit: limit.clamp(..500))
  end

  def start = query["startindex"].to_i.clamp(0..)

  # The part of the list that was asked for
  def page_of(found)
    found = found.drop(start)
    query["limit"].present? ? found.first(query["limit"].to_i.clamp(0..)) : found
  end

  def list(items, total: items.size, start: 0)
    render json: {Items: items, TotalRecordCount: total, StartIndex: start}
  end
end
