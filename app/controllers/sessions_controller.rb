# Signing in through the OpenID Connect provider, and out again
class SessionsController < ApplicationController
  include OidcRedirect

  layout "signed_out"

  allow_unauthenticated_access only: [:new, :create, :callback]
  before_action :finish_setup_first, only: [:new, :create]

  # GET /login
  def new
    redirect_to root_path if signed_in?
  end

  # POST /login
  def create
    provider = Setting.current.oidc_provider
    return redirect_to login_path, alert: "No provider is set up. Run bin/rails canister:reset_login on the server." unless provider

    redirect_to_provider(provider)
  rescue Oidc::Provider::Error => e
    redirect_to login_path, alert: e.message
  end

  # GET /auth/callback
  def callback
    handshake = session.delete(:oidc)
    unless handshake && ActiveSupport::SecurityUtils.secure_compare(params[:state].to_s, handshake["state"])
      return failed("That sign-in has expired. Try again.")
    end
    @linking = handshake["link_to"].present?
    if @linking && !(signed_in? && Current.user.id == handshake["link_to"])
      return failed("You were signed out in the meantime.")
    end
    return failed(params[:error_description].presence || "The provider said #{params[:error]}.") if params[:error].present?
    # Only whoever has the setup code can become the first to sign in
    return redirect_to setup_path if Setup.open? && !session[:setup_code_given]

    provider = Setting.current.oidc_provider
    return failed("No provider is set up.") unless provider

    claims = provider.claims_for(code: params[:code].to_s, redirect_uri: auth_callback_url,
      nonce: handshake["nonce"], code_verifier: handshake["code_verifier"])
    return link(claims) if @linking

    sign_in(User.from_claims(claims), oidc_sid: claims["sid"])
  rescue Oidc::Provider::Error => e
    Rails.logger.warn "[auth] sign-in failed: #{e.message}"
    failed(e.message)
  end

  # DELETE /logout
  def destroy
    sign_out
    redirect_to login_path, notice: "You’re signed out."
  end

  private

  def finish_setup_first
    redirect_to setup_path if Setup.open?
  end

  def link(claims)
    Current.user.link(claims)
    Current.session.update!(oidc_sid: claims["sid"])
    redirect_to settings_sign_in_path, notice: "Connected. You can sign in through your provider now."
  end

  def failed(message)
    if @linking && signed_in?
      return redirect_to settings_sign_in_path, alert: "Saved, but couldn’t connect. #{message}"
    end

    redirect_to Setup.open? ? setup_path : login_path, alert: "Couldn’t sign in. #{message}"
  end
end
