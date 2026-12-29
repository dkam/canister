# Sends the browser to the OpenID Connect provider. SessionsController#callback is
# where it comes back.
module OidcRedirect
  private

  # With link_to, the identity the provider sends back is added to that user, who
  # has to be signed in still, instead of signing in whoever it belongs to.
  def redirect_to_provider(provider, link_to: nil)
    handshake = {
      "state" => SecureRandom.urlsafe_base64(32),
      "nonce" => SecureRandom.urlsafe_base64(32),
      "code_verifier" => SecureRandom.urlsafe_base64(48)
    }
    url = provider.authorization_url(redirect_uri: auth_callback_url, **handshake.symbolize_keys)
    session[:oidc] = handshake.merge("link_to" => link_to&.id)
    redirect_to url, allow_other_host: true
  end
end
