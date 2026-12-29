require "test_helper"
require_relative "../support/oidc_test_helper"

class SetupsControllerTest < ActionDispatch::IntegrationTest
  include OidcTestHelper

  setup do
    User.destroy_all
    stub_provider
  end

  test "an unclaimed Canister asks for the setup code, whatever the page" do
    get videos_path
    assert_redirected_to setup_path
    get login_path
    assert_redirected_to setup_path

    get setup_path
    assert_select "input[name=setup_code]"
    assert_select "input[name='setting[oidc_issuer]']", count: 0
  end

  test "a wrong code gets nowhere" do
    post setup_path, params: {setup_code: "2222-2222-2222"}
    assert_response :unprocessable_entity

    patch setup_path, params: {setting: provider_details}
    assert_redirected_to setup_path
    assert_nil Setting.current.oidc_issuer
  end

  test "the code can be typed sloppily" do
    post setup_path, params: {setup_code: " #{Setup.code.downcase.tr("-", " ")} "}
    assert_redirected_to setup_path
    follow_redirect!
    assert_select "input[name='setting[oidc_issuer]']"
    assert_select "dd", text: "http://www.example.com/auth/callback"
  end

  test "the code, the provider and a sign-in claim it" do
    get videos_path
    enter_code
    patch setup_path, params: {setting: provider_details}
    assert Setup.open?

    come_back_from_provider
    assert_redirected_to videos_path
    assert_equal "Dan", User.sole.name

    get setup_path
    assert_redirected_to root_path
    post setup_path, params: {setup_code: Setup.code}
    assert_redirected_to root_path
  end

  test "someone the provider knows can't claim it without the code" do
    sign_in_browser
    sign_out_browser
    save_provider
    post login_path
    User.destroy_all # reset_login, while they were away at the provider

    come_back_from_provider
    assert_redirected_to setup_path
    assert Setup.open?
  end

  test "a failed sign-in leaves setup open to correct" do
    enter_code
    patch setup_path, params: {setting: provider_details}
    come_back_from_provider({aud: "another-app"})

    assert_redirected_to setup_path
    assert Setup.open?
    follow_redirect!
    assert_select "[role=alert]", text: /Couldn’t sign in/
    assert_select "input[name='setting[oidc_client_id]'][value=canister]"
    assert_no_match "s3cret", response.body
  end

  test "a username and password claim it without a provider" do
    post account_setup_path, params: {user: account}
    assert_redirected_to setup_path
    assert_empty User.all, "needs the code"

    enter_code
    post account_setup_path, params: {user: account.merge(password_confirmation: "different")}
    assert_response :unprocessable_entity
    post account_setup_path, params: {user: {username: "dan", password: "short", password_confirmation: "short"}}
    assert_response :unprocessable_entity
    assert_empty User.all

    post account_setup_path, params: {user: account}
    assert_redirected_to root_path
    get videos_path
    assert_response :success

    post account_setup_path, params: {user: account.merge(username: "eve")}
    assert_equal ["dan"], User.pluck(:username)
  end

  test "an address without a provider is refused" do
    stub_request(:get, "https://typo.example.com/.well-known/openid-configuration").to_raise(SocketError.new("no such host"))
    enter_code
    patch setup_path, params: {setting: provider_details.merge(oidc_issuer: "https://typo.example.com")}

    assert_response :unprocessable_entity
    assert_select "p", text: /can't be reached/
    assert_nil Setting.current.oidc_issuer
  end

  test "the banner is printed until someone has signed in" do
    out = StringIO.new
    Setup.announce(out)
    assert_includes out.string, Setup.code

    sign_in_browser
    out = StringIO.new
    Setup.announce(out)
    assert_empty out.string
  end

  test "reopening forgets the provider and signs everyone out" do
    save_provider
    sign_in_browser
    Setup.reopen!

    assert Setup.open?
    assert_nil Setting.current.oidc_provider
    get videos_path
    assert_redirected_to setup_path
  end

  private

  def enter_code
    post setup_path, params: {setup_code: Setup.code}
  end

  def account
    {username: " Dan ", password: "correct horse", password_confirmation: "correct horse"}
  end

  def provider_details
    {oidc_issuer: "#{ISSUER}/.well-known/openid-configuration", oidc_client_id: CLIENT_ID, oidc_client_secret: "s3cret"}
  end
end
