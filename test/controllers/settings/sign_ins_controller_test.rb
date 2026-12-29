require "test_helper"
require_relative "../../support/oidc_test_helper"

class Settings::SignInsControllerTest < ActionDispatch::IntegrationTest
  include OidcTestHelper

  test "shows who is signed in, and never the secret" do
    save_provider
    get settings_sign_in_path
    assert_select "p", text: /signed in as Dan/
    assert_no_match "s3cret", response.body
  end

  test "changing the provider keeps the secret, unless it's another client" do
    stub_provider
    save_provider

    patch settings_sign_in_path, params: {setting: {oidc_issuer: "#{ISSUER}/", oidc_client_id: CLIENT_ID, oidc_client_secret: ""}}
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
end
