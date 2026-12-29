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

  private

  def set_setting
    @setting = Setting.current
  end
end
