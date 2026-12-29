# The provider calls this itself when someone signs out there, or is removed. The
# signed token is what proves that it's the provider.
class BackchannelLogoutsController < ApplicationController
  allow_unauthenticated_access
  skip_forgery_protection

  # POST /oidc/logout
  def create
    provider = Setting.current.oidc_provider
    return head :bad_request unless provider && params[:logout_token].present?

    claims = provider.logout_claims(params[:logout_token].to_s)
    if claims["sid"].present?
      Session.where(oidc_sid: claims["sid"]).destroy_all
    elsif claims["sub"].present?
      Session.joins(:user).where(users: {issuer: claims["iss"], subject: claims["sub"]}).destroy_all
      # Everywhere, which is also what a provider sends when it removes someone
      Device.joins(:user).where(users: {issuer: claims["iss"], subject: claims["sub"]}).destroy_all
      McpConnection.joins(:user).where(users: {issuer: claims["iss"], subject: claims["sub"]}).destroy_all
    else
      return head :bad_request
    end

    response.cache_control.replace(no_store: true)
    head :ok
  rescue Oidc::Provider::Error => e
    Rails.logger.warn "[auth] refused a logout token: #{e.message}"
    head :bad_request
  end
end
