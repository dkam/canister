require "net/http"

module Tmdb
  # Asks The Movie Database about films. It only ever reads. Titles are sent to TMDB, so
  # there's no client until somebody has saved a key (Setting#tmdb).
  #
  # https://developer.themoviedb.org/reference/intro/getting-started
  class Client
    API = "https://api.themoviedb.org/3"
    IMAGES = "https://image.tmdb.org/t/p"
    # The start of a picture's address is ours, so the rest mustn't lead anywhere else
    IMAGE = %r{\A/[\w-]+\.(?:jpe?g|png|webp)\z}i
    ID = /\A\d{1,10}\z/
    LARGEST_IMAGE = 15.megabytes

    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 15
    NETWORK_ERRORS = [SocketError, SystemCallError, Timeout::Error, IOError, OpenSSL::SSL::SSLError,
      Net::HTTPBadResponse, Net::ProtocolError].freeze

    # Where a browser can load a picture from. Nil if there isn't one.
    def self.image_url(path, size) = ("#{IMAGES}/#{size}#{path}" if path.to_s.match?(IMAGE))

    # TMDB gives everyone two keys, and either will do: a short one that goes in the
    # address, and a long one that goes in a header
    def initialize(key)
      @key = key
    end

    # Raises Unauthorized if the key is no good
    def check = get("/authentication")

    # Films with this title, the likeliest first
    def search(title, year: nil)
      get("/search/movie", {query: title, year: year, include_adult: false}.compact).fetch("results", []).grep(Hash)
    end

    # Everything Canister uses about one film
    def movie(id)
      raise NotFound, "That isn’t a TMDB id." unless id.to_s.match?(ID)

      get("/movie/#{id}", {append_to_response: "credits,release_dates,alternative_titles"})
    end

    # A picture's bytes, nil if TMDB no longer has it
    def image(path, size)
      url = self.class.image_url(path, size) or return
      response = request(URI.parse(url))
      return if response.is_a?(Net::HTTPNotFound)
      raise Error, "TMDB couldn’t send a picture (#{response.code})." unless response.is_a?(Net::HTTPSuccess)

      response.body if response.body.to_s.bytesize.between?(1, LARGEST_IMAGE)
    end

    private

    def get(path, params = {})
      uri = URI.parse("#{API}#{path}")
      params = params.merge(api_key: @key) unless token?
      uri.query = params.to_query if params.any?
      parse(request(uri, token? ? {"Authorization" => "Bearer #{@key}"} : {}))
    end

    def token? = @key.length > 40

    def request(uri, headers = {})
      Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        http.request(Net::HTTP::Get.new(uri, headers))
      end
    rescue *NETWORK_ERRORS => e
      # Without the address, which can have the key in it
      raise Error, "TMDB didn’t answer (#{e.class.name.demodulize.underscore.humanize.downcase})."
    end

    def parse(response)
      case response
      when Net::HTTPSuccess
        answer = JSON.parse(response.body)
        answer.is_a?(Hash) ? answer : raise(Error, "TMDB’s answer made no sense.")
      when Net::HTTPUnauthorized then raise Unauthorized, "TMDB didn’t accept that key."
      when Net::HTTPNotFound then raise NotFound, "TMDB doesn’t have that film."
      when Net::HTTPTooManyRequests then raise Busy, "TMDB is busy."
      else raise Error, "TMDB answered with an error (#{response.code})."
      end
    rescue JSON::ParserError
      raise Error, "TMDB’s answer made no sense."
    end
  end
end
