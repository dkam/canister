# Sends the browser to the OpenID Connect provider. SessionsController#callback is
# where it comes back.
module OidcRedirect
  private

  def redirect_to_provider(provider)
    handshake = {
      "state" => SecureRandom.urlsafe_base64(32),
      "nonce" => SecureRandom.urlsafe_base64(32),
      "code_verifier" => SecureRandom.urlsafe_base64(48)
    }
    url = provider.authorization_url(redirect_uri: auth_callback_url, **handshake.symbolize_keys)
    session[:oidc] = handshake
    redirect_to url, allow_other_host: true
  end
end
