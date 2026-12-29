require "test_helper"

class ApplicationCable::ConnectionTest < ActionCable::Connection::TestCase
  test "live updates need a sign-in too" do
    assert_reject_connection { connect }

    session = User.create!(issuer: "https://auth.example.com", subject: "dan").sessions.create!
    cookies.signed[Authentication::COOKIE] = session.token
    connect
    assert_equal session, connection.current_session
  end
end
