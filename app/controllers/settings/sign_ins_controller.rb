# The OpenID Connect provider, once setup is done. See SetupsController for before.
class Settings::SignInsController < ApplicationController
  include OidcRedirect

  before_action :set_setting

  # GET /settings/sign_in
  def show
  end

  # PATCH /settings/sign_in
  # Goes on to the provider, which tries out the details while there's still someone
  # signed in to correct them, and links the provider to their account.
  def update
    if @setting.update_oidc(params.require(:setting).permit(:oidc_issuer, :oidc_client_id, :oidc_client_secret))
      redirect_to_provider(@setting.oidc_provider, link_to: Current.user)
    else
      render :show, status: :unprocessable_entity
    end
  rescue Oidc::Provider::Error => e
    redirect_to settings_sign_in_path, alert: e.message
  end

  # DELETE /settings/sign_in
  # Turns off signing in with a password, once the provider is linked and so is
  # known to work
  def destroy
    if linked?
      User.turn_off_passwords(keep: Current.session.id)
      redirect_to settings_sign_in_path, notice: "Password sign-in is off."
    else
      redirect_to settings_sign_in_path, alert: "Connect your provider first."
    end
  end

  private

  helper_method def linked?
    Current.user.issuer.present? && Current.user.issuer == @setting.oidc_issuer
  end

  def set_setting
    @setting = Setting.current
  end
end
