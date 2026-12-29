# Where an app collects its tokens. It proves itself with the code or the refresh token
# that it has, so there's no sign-in.
class Oauth::TokensController < ActionController::API
  rate_limit to: 60, within: 1.minute, with: -> { refuse("temporarily_unavailable", status: :too_many_requests) }

  # POST /oauth/token
  def create
    response.headers["Cache-Control"] = "no-store"

    case given(:grant_type)
    when "authorization_code"
      answer McpConnection.redeem(given(:code), client_id: given(:client_id), redirect_uri: given(:redirect_uri), code_verifier: given(:code_verifier))
    when "refresh_token"
      answer McpConnection.refresh(given(:refresh_token), client_id: given(:client_id))
    else
      refuse("unsupported_grant_type")
    end
  end

  private

  def given(name) = params[name].is_a?(String) ? params[name] : nil

  def answer(tokens)
    return refuse("invalid_grant") unless tokens

    render json: {
      access_token: tokens.access, token_type: "Bearer", expires_in: McpConnection::TOKEN_LASTS.to_i,
      refresh_token: tokens.refresh, scope: Oauth::SCOPE
    }
  end

  def refuse(error, status: :bad_request)
    render json: {error: error}, status: status
  end
end
