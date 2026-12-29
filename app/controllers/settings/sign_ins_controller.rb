# The OpenID Connect provider, once setup is done. See SetupsController for before.
class Settings::SignInsController < ApplicationController
  before_action :set_setting

  # GET /settings/sign_in
  def show
  end

  # PATCH /settings/sign_in
  def update
    if @setting.update_oidc(params.require(:setting).permit(:oidc_issuer, :oidc_client_id, :oidc_client_secret))
      redirect_to settings_sign_in_path, notice: "Sign-in settings saved."
    else
      render :show, status: :unprocessable_entity
    end
  end

  # DELETE /settings/sign_in
  # Turns off signing in with a password. Only for someone who came through the
  # provider, which shows that it works.
  def destroy
    if Current.user.issuer
      User.with_password.destroy_all
      redirect_to settings_sign_in_path, notice: "Password sign-in is off."
    else
      redirect_to settings_sign_in_path, alert: "Sign in through your provider first."
    end
  end

  private

  def set_setting
    @setting = Setting.current
  end
end
