require "net/http"

module Jellyfin
  class Error < StandardError; end
  # The server doesn't accept the username and password, or the token
  class Unauthorized < Error; end
  class NotFound < Error; end

  # Talks to a Jellyfin server's API. It only ever reads, apart from signing in and out.
  class Client
    OPEN_TIMEOUT = 3
    READ_TIMEOUT = 10
    # A page of a big library on a slow server
    LIST_TIMEOUT = 60
    PAGE_SIZE = 200
    MAX_REDIRECTS = 3

    INFO = "/System/Info/Public"
    ADDRESS = %r{\Ahttps?://[\w.\-]+(:\d+)?(/[\w.~\-/]*)?\z}i
    # Ids go into addresses that FFmpeg is given, so nothing else will do
    ID = /\A[\h-]{32,36}\z/

    VIDEO_TYPES = "Movie,Episode,Video,MusicVideo"
    NETWORK_ERRORS = [SocketError, SystemCallError, Timeout::Error, IOError, OpenSSL::SSL::SSLError,
      Net::HTTPBadResponse, Net::ProtocolError].freeze

    # The server at an address as someone would type it, as its real address and what it
    # says about itself. It may have moved from http to https, or to another name.
    def self.locate(address)
      url = address.to_s.strip.sub(%r{/(web/?.*)?\z}, "")
      url = "https://#{url}" unless url.match?(%r{\A[a-z]+://}i)

      (MAX_REDIRECTS + 1).times do
        raise Error, "That isn’t a server’s address." unless url.match?(ADDRESS)

        response = new(url: url).request(Net::HTTP::Get, INFO)
        if response.is_a?(Net::HTTPRedirection)
          target = URI.join(url, response["Location"].to_s).to_s
          break if !target.end_with?(INFO) || (url.start_with?("https:") && !target.start_with?("https:"))

          url = target.delete_suffix(INFO)
          next
        end

        info = JSON.parse(response.body) if response.is_a?(Net::HTTPSuccess)
        break unless info.is_a?(Hash) && info["Id"].to_s.match?(ID)

        return [url, info]
      end
      raise Error, "There’s no Jellyfin server at that address."
    rescue JSON::ParserError, URI::Error
      raise Error, "There’s no Jellyfin server at that address."
    end

    def initialize(url:, device_id: nil, token: nil)
      @url = url
      @device_id = device_id
      @token = token
    end

    # Both answer with the token and the user
    def sign_in(username, password)
      post("/Users/AuthenticateByName", {Username: username, Pw: password})
    end

    def sign_in_with_quick_connect(secret)
      post("/Users/AuthenticateWithQuickConnect", {Secret: secret})
    end

    # A code to approve in an app that's signed in already, and the secret that goes with it
    def start_quick_connect
      post("/QuickConnect/Initiate").values_at("Code", "Secret")
    rescue Unauthorized
      raise Error, "Quick Connect is turned off on this server. Use a username and password."
    end

    def quick_connect_approved?(secret)
      get("/QuickConnect/Connect", {secret: secret})["Authenticated"] == true
    rescue NotFound
      raise Error, "That code has expired. Ask for a new one."
    end

    def sign_out = post("/Sessions/Logout")

    def me = get("/Users/Me")

    # The libraries that a user can see
    def views(user_id:)
      get("/UserViews", {userId: user_id}).fetch("Items", [])
    end

    # Every video in a library, a page at a time
    def each_video(view_id, user_id:)
      return enum_for(:each_video, view_id, user_id: user_id) unless block_given?

      start = 0
      loop do
        page = videos(view_id, user_id: user_id, start: start, limit: PAGE_SIZE, timeout: LIST_TIMEOUT).fetch("Items", [])
        page.each { |item| yield item }
        break if page.size < PAGE_SIZE

        start += PAGE_SIZE
      end
    end

    # The shows in a library, by id. Episodes only have their show's name and id.
    def series(view_id, user_id:)
      shows = {}
      loop do
        page = get("/Items", {
          userId: user_id, parentId: view_id, recursive: true, includeItemTypes: "Series",
          fields: "ProviderIds,Overview", sortBy: "SortName", startIndex: shows.size, limit: PAGE_SIZE
        }, timeout: LIST_TIMEOUT).fetch("Items", [])
        known = shows.size
        page.each { |show| shows[show["Id"]] = show }
        return shows if page.size < PAGE_SIZE || shows.size == known
      end
    end

    def videos(view_id, user_id:, start: 0, limit: 1, timeout: READ_TIMEOUT)
      get("/Items", {
        userId: user_id, parentId: view_id, recursive: true, includeItemTypes: VIDEO_TYPES,
        fields: "Path,MediaSources,Overview", sortBy: "DateCreated,SortName", startIndex: start, limit: limit
      }, timeout: timeout)
    end

    def item(id, user_id:) = get("/Items/#{id}", {userId: user_id})

    # An item's picture as a JPEG, nil if there isn't one
    def image(id, type, width:)
      response = request(Net::HTTP::Get, "/Items/#{id}/Images/#{type}", {maxWidth: width, format: "Jpg"})
      response.body if response.is_a?(Net::HTTPSuccess)
    end

    # The original file, untouched. This is what Jellyfin's own players use, and it
    # doesn't need permission to download.
    def stream_uri(id)
      raise Error, "not a Jellyfin id" unless id.to_s.match?(ID)

      uri("/Videos/#{id}/stream", {static: true, mediaSourceId: id})
    end

    def authorization
      fields = {Client: "Canister", Device: "Canister", DeviceId: @device_id, Version: Canister::VERSION, Token: @token}
      "MediaBrowser " + fields.compact.map { |name, value| %(#{name}="#{URI.encode_uri_component(value)}") }.join(", ")
    end

    def request(type, path, params = {}, body: nil, timeout: READ_TIMEOUT)
      uri = uri(path, params)
      request = type.new(uri.request_uri)
      request["Authorization"] = authorization
      if body
        request["Content-Type"] = "application/json"
        request.body = body.to_json
      end

      http = Net::HTTP.new(uri.hostname, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = OPEN_TIMEOUT
      http.read_timeout = timeout
      http.request(request)
    rescue *NETWORK_ERRORS => e
      raise Error, "The server didn’t answer (#{e.class.name.demodulize.underscore.humanize.downcase})."
    end

    private

    def uri(path, params = {})
      uri = URI.parse("#{@url}#{path}")
      uri.query = params.to_query if params.any?
      uri
    end

    def get(path, params = {}, **) = parse(request(Net::HTTP::Get, path, params, **))

    def post(path, body = nil) = parse(request(Net::HTTP::Post, path, body: body))

    def parse(response)
      case response
      when Net::HTTPSuccess then response.body.present? ? JSON.parse(response.body) : {}
      when Net::HTTPUnauthorized then raise Unauthorized, "The server didn’t accept that sign-in."
      when Net::HTTPNotFound then raise NotFound, "The server doesn’t have that."
      else raise Error, "The server answered with an error (#{response.code})."
      end
    rescue JSON::ParserError
      raise Error, "The server’s answer made no sense."
    end
  end
end
