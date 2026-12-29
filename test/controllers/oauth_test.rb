require "test_helper"
require_relative "../support/mcp_test_helper"

class OauthTest < ActionDispatch::IntegrationTest
  include McpTestHelper

  test "a 401 leads to how to sign in" do
    sign_out_browser
    post mcp_path
    assert_response :unauthorized
    address = response.headers["WWW-Authenticate"][/resource_metadata="([^"]+)"/, 1]

    get address
    assert_equal "http://www.example.com/mcp", response.parsed_body["resource"]
    server = response.parsed_body["authorization_servers"].sole

    get "#{server}/.well-known/oauth-authorization-server"
    details = response.parsed_body
    assert_equal server, details["issuer"]
    assert_equal ["S256"], details["code_challenge_methods_supported"]
    # Claude needs both of these
    assert details["client_id_metadata_document_supported"]
    assert_includes details["token_endpoint_auth_methods_supported"], "none"
  end

  test "signs in first, then asks, and only then connects" do
    stub_claude
    sign_out_browser
    get oauth_authorize_path, params: authorization, headers: {"Accept" => "text/html"}
    assert_redirected_to login_path

    sign_in_browser
    get oauth_authorize_path, params: authorization
    assert_response :success
    assert_select "h1", "Connect Claude?"
    assert_select "strong", "claude.ai"
    assert_select "[role=note]", 0
    assert_empty McpConnection.all

    fields = css_select("form input[type=hidden]").to_h { |field| [field["name"], field["value"]] }
    post oauth_authorize_path, params: fields.merge(decision: "allow")
    assert response.location.start_with?("#{CALLBACK}?")
    answer = answer_sent_back
    assert_equal ["s1", "http://www.example.com"], answer.values_at("state", "iss")

    tokens = redeem(answer["code"])
    assert_equal ["Bearer", 3600], tokens.values_at("token_type", "expires_in")
    assert_equal "no-store", response.headers["Cache-Control"]
    ask(tokens["access_token"], "ping")
    assert_response :success
    assert_equal "Dan", McpConnection.connected.sole.user.name
  end

  test "cancelling connects nothing" do
    stub_claude
    post oauth_authorize_path, params: authorization(decision: "deny")
    assert_equal "access_denied", answer_sent_back["error"]
    assert_empty McpConnection.all
  end

  test "an app that isn't Claude is refused, and nobody is sent anywhere" do
    stub_claude
    [
      {client_id: "https://evil.example.com/client"}, {client_id: "https://claude.ai.evil.example.com/oauth/x"},
      {client_id: "https://claude.ai/oauth/../x"}, {client_id: nil}, {client_id: ["a"]},
      {redirect_uri: "https://evil.example.com/callback"}, {redirect_uri: "https://claude.ai/elsewhere"},
      {redirect_uri: "http://localhost:1234/callback"}, {redirect_uri: nil}
    ].each do |change|
      post oauth_authorize_path, params: authorization(**change, decision: "allow")
      assert_response :bad_request, change.inspect
      assert_nil response.location
    end
    assert_empty McpConnection.all
    assert_not_requested :get, /evil/
  end

  test "Claude's document has to be about Claude, and has to be there" do
    stub_claude(client_id: "https://claude.ai/oauth/other")
    get oauth_authorize_path, params: authorization
    assert_response :bad_request

    stub_request(:get, CLAUDE).to_timeout
    get oauth_authorize_path, params: authorization
    assert_response :bad_request
    assert_select "p", /claude.ai can’t be reached/
  end

  test "Claude Code can listen on any port, but only on this computer" do
    stub_claude(id: CLAUDE_CODE, name: "Claude Code", redirect_uris: ["http://localhost/callback", "http://127.0.0.1/callback"])
    ["http://localhost:3118/callback", "http://127.0.0.1:50000/callback"].each do |uri|
      get oauth_authorize_path, params: authorization(client_id: CLAUDE_CODE, redirect_uri: uri)
      assert_response :success
      assert_select "[role=note]", /on this computer/
    end
    ["http://localhost:3118/other", "http://localhost:3118@evil.example.com/callback", "http://localhost.evil.example.com/callback",
      "https://localhost:3118/callback", "http://localhost:3118/callback?x=1", "http://localhost:3118/callback\n"].each do |uri|
      get oauth_authorize_path, params: authorization(client_id: CLAUDE_CODE, redirect_uri: uri)
      assert_response :bad_request, uri
    end
  end

  test "needs PKCE, and a request meant for this server" do
    stub_claude
    {
      {code_challenge: nil} => "invalid_request", {code_challenge_method: "plain"} => "invalid_request",
      {response_type: "token"} => "unsupported_response_type", {resource: "https://other.example.com/mcp"} => "invalid_target"
    }.each do |change, error|
      assert_equal error, allow(**change)["error"], change.inspect
    end
    assert_empty McpConnection.all
  end

  test "a code works once, soon, and only for whoever asked for it" do
    stub_claude
    code = allow["code"]
    [{code_verifier: "w" * 43}, {code_verifier: nil}, {client_id: CLAUDE_CODE}, {redirect_uri: "https://claude.ai/x"}, {code: "x"}, {code: nil}].each do |change|
      assert_equal "invalid_grant", redeem(code, **change)["error"], change.inspect
      assert_response :bad_request
    end
    assert redeem(code)["access_token"]
    assert_equal "invalid_grant", redeem(code)["error"]

    code = allow["code"]
    travel McpConnection::CODE_LASTS + 1.second do
      assert_equal "invalid_grant", redeem(code)["error"]
    end
  end

  test "tokens are replaced when they're refreshed" do
    first = connect_claude
    travel McpConnection::TOKEN_LASTS + 1.second
    ask(first["access_token"], "ping")
    assert_response :unauthorized
    assert_match 'error="invalid_token"', response.headers["WWW-Authenticate"]

    second = refresh(first["refresh_token"])
    ask(second["access_token"], "ping")
    assert_response :success
  end

  test "a refresh can be tried again at once, but later it's taken as stolen" do
    first = connect_claude
    refresh(first["refresh_token"])
    second = refresh(first["refresh_token"])
    assert second["access_token"]

    travel McpConnection::RETRY_WITHIN + 1.second
    assert_equal "invalid_grant", refresh(first["refresh_token"])["error"]
    ask(second["access_token"], "ping")
    assert_response :unauthorized
    assert_empty McpConnection.all
  end

  test "only digests of the tokens are kept" do
    tokens = connect_claude
    kept = McpConnection.sole.attributes.to_json
    assert_no_match(/#{tokens["access_token"]}|#{tokens["refresh_token"]}/, kept)
  end

  test "an app's token and Claude's don't work in place of each other" do
    device = User.sole.devices.new(name: "Living Room").connect!
    claude = connect_claude["access_token"]

    ask(device, "ping")
    assert_response :unauthorized
    get "/jellyfin/Users/Me", headers: {"X-Emby-Token" => claude}
    assert_response :unauthorized
  end

  test "it's listed under Devices, where it can be disconnected" do
    token = connect_claude["access_token"]
    get settings_devices_path
    assert_select "code", "http://www.example.com/mcp"
    assert_select "li", /Claude/

    delete settings_mcp_connection_path(McpConnection.sole)
    assert_redirected_to settings_devices_path
    ask(token, "ping")
    assert_response :unauthorized
  end

  test "can't disconnect somebody else's, and merging users keeps it" do
    connect_claude
    connection = McpConnection.sole
    sam = User.create!(issuer: "https://auth.example.com", subject: "sam")
    connection.update!(user: sam)
    assert_raises(ActiveRecord::RecordNotFound) { delete settings_mcp_connection_path(connection) }

    User.find_by!(subject: "dan").link({"iss" => "https://auth.example.com", "sub" => "sam", "name" => "Sam"})
    assert_equal "Sam", connection.reload.user.name
  end
end
