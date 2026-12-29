require "net/http"

module Oauth
  # An app that asks to use /mcp. Its id is the address of a document that says what it's
  # called and where it may be sent back to (a Client ID Metadata Document), so there's
  # nothing to register.
  #
  # Only Claude's are accepted. That also means that nobody can have Canister fetch an
  # address of their choosing.
  class Client
    class Error < StandardError; end

    HOST = "claude.ai"
    ID = %r{\Ahttps://claude\.ai/oauth/[\w\-]+\z}
    CALLBACK = %r{\Ahttps://claude\.ai/[\w\-./]+\z}
    # Claude Code listens on whichever port is free
    LOOPBACK = %r{\A(http://(?:localhost|127\.0\.0\.1|\[::1\]))(?::\d{1,5})?(/[\w\-./]*)\z}

    NETWORK_ERRORS = Oidc::Provider::NETWORK_ERRORS

    attr_reader :id, :name

    def self.find(id)
      raise Error, "Only Claude can connect here." unless id.is_a?(String) && id.match?(ID)

      new(id, Rails.cache.fetch("oauth/client/#{id}", expires_in: 1.hour) { fetch(id) })
    end

    def self.fetch(id)
      uri = URI(id)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 5, read_timeout: 5) do |http|
        http.get(uri.request_uri, "Accept" => "application/json")
      end
      raise Error, "Claude’s details can’t be read from #{HOST} (HTTP #{response.code})." unless response.is_a?(Net::HTTPOK)

      document = JSON.parse(response.body)
      unless document.is_a?(Hash) && document["client_id"] == id && document["redirect_uris"].is_a?(Array)
        raise Error, "Claude’s details at #{HOST} aren’t what they should be."
      end
      document.slice("client_name", "redirect_uris")
    rescue JSON::ParserError
      raise Error, "Claude’s details at #{HOST} aren’t what they should be."
    rescue *NETWORK_ERRORS => e
      raise Error, "#{HOST} can’t be reached (#{e.class.name.demodulize.underscore.humanize.downcase})."
    end
    private_class_method :fetch

    def self.loopback?(uri) = uri.match?(LOOPBACK)

    def initialize(id, document)
      @id = id
      @name = document["client_name"].to_s.first(50).presence || "Claude"
      @redirect_uris = document["redirect_uris"].grep(String)
    end

    def redirects_to?(uri)
      return false unless uri.is_a?(String)
      return @redirect_uris.include?(uri.sub(LOOPBACK, '\1\2')) if self.class.loopback?(uri)

      uri.match?(CALLBACK) && @redirect_uris.include?(uri)
    end
  end
end
