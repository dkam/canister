# A stand-in OpenID Connect provider: its documents are stubbed with WebMock, and
# its tokens are really signed.
module OidcTestHelper
  ISSUER = "https://auth.example.com"
  CLIENT_ID = "canister"
  KEY = JWT::JWK.new(OpenSSL::PKey::RSA.generate(2048))
  OTHER_KEY = JWT::JWK.new(OpenSSL::PKey::RSA.generate(2048))

  def stub_provider(**changes)
    stub_request(:get, "#{ISSUER}/.well-known/openid-configuration").to_return_json(body: {
      issuer: ISSUER,
      authorization_endpoint: "#{ISSUER}/oauth/authorize",
      token_endpoint: "#{ISSUER}/oauth/token",
      jwks_uri: "#{ISSUER}/jwks.json"
    }.merge(changes))
    stub_request(:get, "#{ISSUER}/jwks.json").to_return_json(body: {keys: [KEY.export]})
  end

  def save_provider
    Setting.current.update!(oidc_issuer: ISSUER, oidc_client_id: CLIENT_ID, oidc_client_secret: "s3cret")
  end

  def token(claims = {}, key: KEY, algorithm: "RS256")
    payload = {iss: ISSUER, aud: CLIENT_ID, sub: "dan", iat: Time.now.to_i, exp: 5.minutes.from_now.to_i}.merge(claims)
    JWT.encode(payload.compact, key&.signing_key, algorithm, {kid: key&.kid})
  end

  # Follows the redirect to the provider and comes back with a token. Returns the
  # query the provider was sent.
  def come_back_from_provider(claims = {}, state: nil, **token_options)
    assert_response :redirect
    assert response.location.start_with?("#{ISSUER}/oauth/authorize?"), response.location
    query = Rack::Utils.parse_query(URI(response.location).query)
    stub_request(:post, "#{ISSUER}/oauth/token")
      .to_return_json(body: {id_token: token({nonce: query["nonce"], name: "Dan"}.merge(claims), **token_options)})
    get auth_callback_path, params: {code: "abc", state: state || query["state"]}
    query
  end
end
