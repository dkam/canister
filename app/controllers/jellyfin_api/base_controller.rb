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
  def query = @query ||= plain(request.query_parameters)

  def body = @body ||= plain(request.request_parameters)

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
  def continue_watching
    limit = query["limit"].presence&.to_i&.clamp(1..100) || 24
    ContinueWatching.new(user, videos: JellyfinApi::ItemQuery.new(query.slice("parentid"), user: user).videos, limit: limit)
  end

  def list(items, total: items.size, start: 0)
    render json: {Items: items, TotalRecordCount: total, StartIndex: start}
  end
end
