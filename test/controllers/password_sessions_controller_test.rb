require "test_helper"

class PasswordSessionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_out_browser
    User.destroy_all
    User.create!(username: "dan", password: "correct horse")
  end

  test "the right password leads back to the page" do
    get videos_path
    follow_redirect!
    assert_select "input[name=password]"
    assert_select "button", text: /Continue to/, count: 0

    post login_password_path, params: {username: "Dan ", password: "correct horse"}
    assert_redirected_to videos_path
    get videos_path
    assert_response :success
  end

  test "anything else is refused" do
    # Someone from a provider has no username and no password
    User.create!(issuer: "https://auth.example.com", subject: "eve")
    [["dan", "wrong"], ["dan", ""], ["eve", "correct horse"], ["", ""]].each do |username, password|
      post login_password_path, params: {username: username, password: password}
      assert_redirected_to login_path
    end
    assert_empty Session.all
  end
end
