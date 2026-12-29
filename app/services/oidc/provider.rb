require "net/http"

module Oidc
  # Talks to an OpenID Connect provider, such as Clinch: finds its endpoints, sends
  # people there to sign in, and checks the tokens it hands back.
  class Provider
    # The message is meant for the person who is signing in or setting this up
    class Error < StandardError; end

    # Only algorithms with a public key, so neither an unsigned token nor one signed
    # with something that isn't secret is ever accepted
    ALGORITHMS = %w[RS256 RS384 RS512 PS256 PS384 PS512 ES256 ES384 ES512].freeze
    SCOPES = "openid profile email".freeze
    LOGOUT_EVENT = "http://schemas.openid.net/event/backchannel-logout".freeze
    CLOCK_DRIFT = 30 # seconds

    NETWORK_ERRORS = [SocketError, SystemCallError, Timeout::Error, IOError, OpenSSL::SSL::SSLError,
      Net::ProtocolError, Net::HTTPBadResponse].freeze

    def initialize(issuer:, client_id:, client_secret: nil)
      @issuer = issuer
      @client_id = client_id
      @client_secret = client_secret
    end

    # The issuer as the provider itself writes it, which is what its tokens carry.
    # Only a trailing slash may differ from what was typed.
    def confirmed_issuer
      declared = discovery["issuer"].to_s
      return declared if declared.chomp("/") == @issuer.chomp("/")

      raise Error, "The provider answered, but calls itself #{declared.presence || "nothing"}. Enter that address instead."
    end

    def authorization_url(redirect_uri:, state:, nonce:, code_verifier:)
      uri = endpoint("authorization_endpoint")
      query = URI.decode_www_form(uri.query.to_s) + {
        response_type: "code",
        client_id: @client_id,
        redirect_uri: redirect_uri,
        scope: SCOPES,
        state: state,
        nonce: nonce,
        code_challenge: Base64.urlsafe_encode64(Digest::SHA256.digest(code_verifier), padding: false),
        code_challenge_method: "S256"
      }.to_a
      uri.query = URI.encode_www_form(query)
      uri.to_s
    end

    # Swaps the code from the callback for an ID token, and returns what it says
    def claims_for(code:, redirect_uri:, nonce:, code_verifier:)
      token = exchange(code: code, redirect_uri: redirect_uri, code_verifier: code_verifier)["id_token"]
      raise Error, "The provider didn't send an ID token." if token.blank?

      claims = verify(token)
      unless ActiveSupport::SecurityUtils.secure_compare(claims["nonce"].to_s, nonce)
        raise Error, "The ID token belongs to another sign-in."
      end
      raise Error, "The ID token was issued to another app." if claims.key?("azp") && claims["azp"] != @client_id

      claims
    end

    # What a back-channel logout token says: whose session ("sid") or which person
    # ("sub") the provider has signed out
    def logout_claims(token)
      claims = verify(token)
      events = claims["events"]
      # A nonce would make this an ID token
      unless events.is_a?(Hash) && events.key?(LOGOUT_EVENT) && !claims.key?("nonce")
        raise Error, "That isn't a logout token."
      end

      claims
    end

    private

    def verify(token)
      claims, _header = JWT.decode(token, nil, true,
        algorithms: ALGORITHMS, jwks: ->(_options) { signing_keys }, allow_nil_kid: true,
        iss: @issuer, verify_iss: true,
        aud: @client_id, verify_aud: true,
        required_claims: %w[iss aud exp iat], verify_iat: true, leeway: CLOCK_DRIFT)
      claims
    rescue JWT::DecodeError => e
      raise Error, "The provider's token didn't check out: #{e.message}."
    end

    # Fetched each time. Signing in is rare, and a cached copy would miss new keys.
    def signing_keys
      keys = Array(get_json(endpoint("jwks_uri"))["keys"])
      # Providers may list keys for other uses, which JWT refuses to load
      JWT::JWK::Set.new(keys.select { |key| %w[RSA EC].include?(key["kty"]) && key["use"] != "enc" })
    end

    def exchange(code:, redirect_uri:, code_verifier:)
      request = Net::HTTP::Post.new(endpoint("token_endpoint"))
      form = {grant_type: "authorization_code", code: code, redirect_uri: redirect_uri, code_verifier: code_verifier}

      if @client_secret && basic_auth?
        request.basic_auth(URI.encode_www_form_component(@client_id), URI.encode_www_form_component(@client_secret))
      else
        form[:client_id] = @client_id
        form[:client_secret] = @client_secret if @client_secret
      end
      request.set_form_data(form)

      perform(request) do |response|
        reason = parse(response)
        detail = reason["error_description"].presence || reason["error"].presence || "HTTP #{response.code}"
        raise Error, "The provider refused the sign-in: #{detail}."
      end
    end

    # Basic is what a provider supports when it doesn't say
    def basic_auth?
      methods = discovery["token_endpoint_auth_methods_supported"]
      methods.blank? || methods.include?("client_secret_basic")
    end

    def discovery
      @discovery ||= get_json(URI.parse("#{@issuer.chomp("/")}/.well-known/openid-configuration"))
    end

    def endpoint(name)
      uri = URI.parse(discovery[name].to_s)
      raise Error, "The provider gives no #{name} in its discovery document." unless uri.is_a?(URI::HTTP) && uri.host.present?

      uri
    rescue URI::InvalidURIError
      raise Error, "The provider gives a broken #{name} in its discovery document."
    end

    def get_json(uri)
      perform(Net::HTTP::Get.new(uri)) do |response|
        raise Error, "The provider answered HTTP #{response.code} at #{uri}."
      end
    end

    # Yields the response if it isn't a success
    def perform(request)
      request["Accept"] = "application/json"
      uri = request.uri
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 5, read_timeout: 10) do |http|
        http.request(request)
      end
      yield response unless response.is_a?(Net::HTTPSuccess)

      parse(response).presence || raise(Error, "The provider didn't answer with JSON at #{uri}.")
    rescue *NETWORK_ERRORS => e
      raise Error, "The provider can't be reached at #{uri} (#{e.message})."
    end

    def parse(response)
      json = JSON.parse(response.body.to_s)
      json.is_a?(Hash) ? json : {}
    rescue JSON::ParserError
      {}
    end
  end
end
