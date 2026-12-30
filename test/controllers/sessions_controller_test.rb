require "test_helper"
require_relative "../support/oidc_test_helper"

class SessionsControllerTest < ActionDispatch::IntegrationTest
  include OidcTestHelper

  # Anything not listed here must turn away a browser that isn't signed in
  PUBLIC = %w[rails/health setups sessions#new sessions#create sessions#callback password_sessions backchannel_logouts
    jellyfin_api/system#public_info jellyfin_api/system#ping jellyfin_api/images#show jellyfin_api/sign_ins#enabled
    jellyfin_api/sign_ins#initiate jellyfin_api/sign_ins#status jellyfin_api/sign_ins#with_code jellyfin_api/sign_ins#with_password
    oauth/metadata oauth/tokens shared_videos]

  setup do
    sign_out_browser
    save_provider
    stub_provider
  end

  test "no route answers without a sign-in, unless it's meant to" do
    checked = 0
    Rails.application.routes.routes.each do |route|
      controller, action = route.defaults.values_at(:controller, :action)
      next if controller.nil? || controller.start_with?("rails/", "turbo/", "action_mailbox/")
      next if PUBLIC.include?(controller) || PUBLIC.include?("#{controller}##{action}")

      # Some routes are left over from before and have no action
      next unless "#{controller}_controller".camelize.constantize.method_defined?(action)

      path = route.path.spec.to_s.delete_suffix("(.:format)").gsub(/[:*]\w+/, "1")
      process(route.verb.split("|").first.downcase.to_sym, path, headers: {"Accept" => "*/*"})
      assert_response :unauthorized, "#{route.verb} #{path}"
      checked += 1
    end
    assert_operator checked, :>, 50
  end

  test "a page leads to sign in and back again" do
    get videos_path(q: "cats")
    assert_redirected_to login_path
    post login_path
    query = come_back_from_provider({sid: "s1"})

    assert_redirected_to videos_path(q: "cats")
    assert_equal "http://www.example.com/auth/callback", query["redirect_uri"]
    assert_equal "S256", query["code_challenge_method"]
    assert_requested(:post, "#{ISSUER}/oauth/token", basic_auth: [CLIENT_ID, "s3cret"]) do |request|
      verifier = Rack::Utils.parse_query(request.body)["code_verifier"]
      Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false) == query["code_challenge"]
    end
    get videos_path
    assert_response :success
  end

  test "signing in again finds the same person" do
    2.times do |i|
      sign_out_browser
      post login_path
      come_back_from_provider({name: "Name #{i}"})
    end
    assert_equal 1, User.count
    assert_equal "Name 1", User.sole.name
  end

  test "tokens that don't check out are refused" do
    {
      "another app's" => [{aud: "other"}],
      "another provider's" => [{iss: "https://evil.example.com"}],
      "an expired one" => [{exp: 5.minutes.ago.to_i}],
      "one without an expiry" => [{exp: nil}],
      "another sign-in's" => [{nonce: "other"}],
      "one without a nonce" => [{nonce: nil}],
      "one signed with another key" => [{}, {key: OTHER_KEY}],
      "an unsigned one" => [{}, {key: nil, algorithm: "none"}]
    }.each do |what, (claims, options)|
      post login_path
      come_back_from_provider(claims, **options.to_h)
      assert_redirected_to login_path, what
      get videos_path
      assert_redirected_to login_path, what
    end
  end

  test "the callback only works for the browser that set out, and once" do
    post login_path
    come_back_from_provider(state: "forged")
    assert_redirected_to login_path

    post login_path
    query = come_back_from_provider
    get auth_callback_path, params: {code: "abc", state: query["state"]}
    assert_redirected_to login_path
  end

  test "the provider's refusal is shown" do
    post login_path
    state = Rack::Utils.parse_query(URI(response.location).query)["state"]
    get auth_callback_path, params: {state: state, error: "access_denied", error_description: "Not in a group"}
    follow_redirect!
    assert_select "[role=alert]", text: /Not in a group/
  end

  test "signing out ends the session, not just the cookie" do
    session = sign_in_browser
    delete logout_path
    assert_redirected_to login_path
    assert_not Session.exists?(session.id)
  end

  test "a session ends by itself" do
    sign_in_browser
    travel Session::LIFETIME + 1.minute do
      get videos_path
      assert_redirected_to login_path
    end
  end

  test "the provider can end a session" do
    ended = sign_in_browser
    ended.update!(oidc_sid: "s1")
    kept = ended.user.sessions.create!(oidc_sid: "s2")

    post oidc_logout_path, params: {logout_token: token({sid: "s1", events: {Oidc::Provider::LOGOUT_EVENT => {}}})}
    assert_response :success
    assert_equal [kept], Session.all.to_a

    User.find_by!(subject: "dan").devices.new(name: "Living Room").connect!
    User.find_by!(subject: "dan").mcp_connections.create!(client_id: "https://claude.ai/oauth/claude", name: "Claude")
    post oidc_logout_path, params: {logout_token: token({events: {Oidc::Provider::LOGOUT_EVENT => {}}})}
    assert_empty Session.all
    assert_empty Device.all
    assert_empty McpConnection.all
  end

  test "nothing else can end a session" do
    sign_in_browser.update!(oidc_sid: "s1")
    event = {Oidc::Provider::LOGOUT_EVENT => {}}
    [token({sid: "s1"}), token({sid: "s1", events: event, nonce: "n"}),
      token({sid: "s1", events: event}, key: OTHER_KEY), "rubbish", nil].each do |bad|
      post oidc_logout_path, params: {logout_token: bad}
      assert_response :bad_request
    end
    assert_equal 1, Session.count
  end
end
