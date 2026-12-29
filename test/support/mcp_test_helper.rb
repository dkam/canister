# Connects to /mcp as Claude does: its document is stubbed, and the rest is real
module McpTestHelper
  CLAUDE = "https://claude.ai/oauth/mcp-oauth-client-metadata"
  CALLBACK = "https://claude.ai/api/mcp/auth_callback"
  CLAUDE_CODE = "https://claude.ai/oauth/claude-code-client-metadata"
  VERIFIER = "v" * 43

  def stub_claude(id: CLAUDE, name: "Claude", redirect_uris: [CALLBACK], **changes)
    stub_request(:get, id).to_return_json(body: {client_id: id, client_name: name, redirect_uris: redirect_uris}.merge(changes))
  end

  def authorization(**changes)
    {client_id: CLAUDE, redirect_uri: CALLBACK, response_type: "code", state: "s1", code_challenge_method: "S256",
     code_challenge: Base64.urlsafe_encode64(Digest::SHA256.digest(VERIFIER), padding: false),
     resource: "http://www.example.com/mcp"}.merge(changes)
  end

  def allow(**changes)
    post oauth_authorize_path, params: authorization(**changes, decision: "allow")
    answer_sent_back
  end

  # What the browser takes back to the app
  def answer_sent_back
    assert_response :see_other
    Rack::Utils.parse_query(URI(response.location).query)
  end

  def redeem(code, **changes)
    post oauth_token_path, params: {grant_type: "authorization_code", code: code, client_id: CLAUDE, redirect_uri: CALLBACK,
                                    code_verifier: VERIFIER}.merge(changes)
    response.parsed_body
  end

  def refresh(token, **changes)
    post oauth_token_path, params: {grant_type: "refresh_token", refresh_token: token, client_id: CLAUDE}.merge(changes)
    response.parsed_body
  end

  def connect_claude
    stub_claude
    redeem(allow["code"])
  end

  def ask(token, method, params = {}, headers: {}, **options)
    post mcp_path, params: {jsonrpc: "2.0", id: 1, method: method, params: params}, as: :json, **options,
      headers: {"Authorization" => "Bearer #{token}", "Accept" => "application/json, text/event-stream"}.merge(headers)
    response.parsed_body
  end

  # The answer of a tool, and whether it was an error
  def use_tool(token, name, **arguments)
    result = ask(token, "tools/call", {name: name, arguments: arguments}).fetch("result")
    [JSON.parse(result.dig("content", 0, "text")), result["isError"]]
  end
end
