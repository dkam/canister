# Asks the signed-in user whether an app may use /mcp, and sends the browser back to the
# app with the answer.
class Oauth::AuthorizationsController < ApplicationController
  layout "signed_out"

  # Nothing goes back to an address until it's known to be the app's own
  before_action :find_client
  before_action :check_request

  # GET /oauth/authorize
  def show
  end

  # POST /oauth/authorize
  def create
    return send_back(error: "access_denied") unless params[:decision] == "allow"

    send_back(code: McpConnection.approve(user: Current.user, client: @client,
      redirect_uri: @redirect_uri, code_challenge: params[:code_challenge]))
  end

  private

  def find_client
    @client = Oauth::Client.find(params[:client_id])
    @redirect_uri = params[:redirect_uri]
    raise Oauth::Client::Error, "Claude asked to be sent back to an address that isn’t its own." unless @client.redirects_to?(@redirect_uri)
  rescue Oauth::Client::Error => e
    @message = e.message
    render :refused, status: :bad_request
  end

  def check_request
    if params[:response_type] != "code"
      send_back(error: "unsupported_response_type")
    elsif params[:code_challenge_method] != "S256" || !params[:code_challenge].to_s.match?(/\A[\w\-]{43}\z/)
      send_back(error: "invalid_request", error_description: "PKCE with S256 is required")
    elsif params[:resource].present? && params[:resource].to_s.chomp("/").downcase != mcp_url.downcase
      send_back(error: "invalid_target")
    end
  end

  def send_back(**answer)
    answer[:state] = params[:state] if params[:state].is_a?(String)
    redirect_to "#{@redirect_uri}?#{answer.merge(iss: request.base_url).to_query}", allow_other_host: true, status: :see_other
  end
end
