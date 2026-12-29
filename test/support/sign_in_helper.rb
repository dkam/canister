# Signs the test's browser in, as every page needs it. A test about signing in
# starts with sign_out_browser.
module SignInHelper
  def sign_in_browser(user = User.create_with(name: "Dan").find_or_create_by!(issuer: "https://auth.example.com", subject: "dan"))
    session = user.sessions.create!
    jar = ActionDispatch::TestRequest.create.cookie_jar
    jar.signed[Authentication::COOKIE] = session.token
    cookies[Authentication::COOKIE.to_s] = jar[Authentication::COOKIE]
    session
  end

  def sign_out_browser
    Session.delete_all
    cookies.delete(Authentication::COOKIE.to_s)
  end
end

class ActionDispatch::IntegrationTest
  include SignInHelper
  setup { sign_in_browser }
end
