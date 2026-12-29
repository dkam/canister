# Signing in with the username and password made at setup
class PasswordSessionsController < ApplicationController
  allow_unauthenticated_access
  rate_limit to: 10, within: 5.minutes,
    with: -> { redirect_to login_path, alert: "Too many attempts. Try again in 5 minutes." }

  # POST /login/password
  def create
    user = User.authenticate_by(username: params[:username].to_s, password: params[:password].to_s)
    return sign_in(user) if user

    redirect_to login_path, alert: "That username and password don’t match."
  end
end
