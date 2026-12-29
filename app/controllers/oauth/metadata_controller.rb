# Tells an app how to sign in to /mcp. It starts from the address in the 401 it got there.
class Oauth::MetadataController < ActionController::API
  # GET /.well-known/oauth-protected-resource/mcp (RFC 9728)
  def resource
    render json: {
      resource: mcp_url,
      authorization_servers: [request.base_url],
      scopes_supported: [Oauth::SCOPE],
      bearer_methods_supported: ["header"],
      resource_name: "Canister"
    }
  end

  # GET /.well-known/oauth-authorization-server (RFC 8414)
  def server
    render json: {
      issuer: request.base_url,
      authorization_endpoint: oauth_authorize_url,
      token_endpoint: oauth_token_url,
      scopes_supported: [Oauth::SCOPE, "offline_access"],
      response_types_supported: ["code"],
      grant_types_supported: ["authorization_code", "refresh_token"],
      # Claude looks for "none" and the last of these before it identifies itself by its
      # document. See Oauth::Client.
      token_endpoint_auth_methods_supported: ["none"],
      code_challenge_methods_supported: ["S256"],
      authorization_response_iss_parameter_supported: true,
      client_id_metadata_document_supported: true
    }
  end
end
