require "test_helper"
require_relative "../../support/oidc_test_helper"

class Settings::SignInsControllerTest < ActionDispatch::IntegrationTest
  include OidcTestHelper

  setup { stub_provider }

  test "shows who is signed in, and never the secret" do
    save_provider
    get settings_sign_in_path
    assert_select "p", text: /signed in as Dan/
    assert_no_match "s3cret", response.body
  end

  test "saving the provider links it to the account in use" do
    account = sign_in_with_password
    save_and_come_back({sid: "s1"})
    assert_redirected_to settings_sign_in_path
    assert_equal account, User.sole
    assert_equal [ISSUER, "dan", "dan"], account.reload.values_at(:issuer, :subject, :username)
    assert_equal "s1", account.sessions.sole.oidc_sid

    delete logout_path
    post login_path
    come_back_from_provider
    get settings_sign_in_path
    assert_equal account, User.sole
  end

  test "linking someone who has signed in before merges the two" do
    before = sign_in_browser
    account = sign_in_with_password(others: true)
    save_and_come_back
    assert_equal account, User.sole
    assert_includes account.sessions, before
  end

  test "a provider that fails is reported, and links nothing" do
    account = sign_in_with_password
    save_and_come_back({aud: "another-app"})
    assert_redirected_to settings_sign_in_path
    assert_nil account.reload.issuer
    follow_redirect!
    assert_select "div", text: /couldn’t connect/
  end

  test "nothing is linked for someone who has signed out, or changed, on the way" do
    sign_in_with_password
    patch settings_sign_in_path, params: {setting: {oidc_issuer: ISSUER, oidc_client_id: CLIENT_ID}}
    other = User.create!(issuer: ISSUER, subject: "eve")
    sign_in_browser(other)
    come_back_from_provider
    assert_equal "eve", other.reload.subject
    assert_nil User.find_by(username: "dan").issuer
  end

  test "the password can be turned off once the provider is linked" do
    account = sign_in_with_password
    delete settings_sign_in_path
    assert account.reload.password_digest

    elsewhere = account.sessions.create!
    save_and_come_back({sid: "s1"})
    get settings_sign_in_path
    assert_select "button", text: "Turn off password"
    delete settings_sign_in_path

    assert_nil account.reload.password_digest
    assert_not Session.exists?(elsewhere.id)
    get settings_sign_in_path
    assert_response :success
  end

  test "changing the provider keeps the secret, unless it's another client" do
    stub_provider
    save_provider

    patch settings_sign_in_path, params: {setting: {oidc_issuer: "#{ISSUER}/", oidc_client_id: CLIENT_ID, oidc_client_secret: ""}}
    come_back_from_provider
    assert_redirected_to settings_sign_in_path
    assert_equal ISSUER, Setting.current.oidc_issuer
    assert_equal "s3cret", Setting.current.oidc_client_secret

    patch settings_sign_in_path, params: {setting: {oidc_issuer: ISSUER, oidc_client_id: "other", oidc_client_secret: ""}}
    assert_nil Setting.current.oidc_client_secret
  end

  test "a provider that calls itself something else is refused" do
    stub_provider(issuer: "https://other.example.com")
    patch settings_sign_in_path, params: {setting: {oidc_issuer: ISSUER, oidc_client_id: CLIENT_ID}}

    assert_response :unprocessable_entity
    assert_select "p", text: /calls itself https:\/\/other.example.com/
    assert_nil Setting.current.oidc_issuer
  end

  private

  def sign_in_with_password(others: false)
    User.destroy_all unless others
    account = User.create!(username: "dan", password: "correct horse")
    sign_in_browser(account)
    account
  end

  def save_and_come_back(claims = {})
    patch settings_sign_in_path, params: {setting: {oidc_issuer: ISSUER, oidc_client_id: CLIENT_ID, oidc_client_secret: "s3cret"}}
    come_back_from_provider(claims)
  end
end
