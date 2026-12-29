# Claims a new Canister: the setup code from the log first, then an OpenID Connect
# provider, or a username and password. The first sign-in closes this. See Setup.
class SetupsController < ApplicationController
  include OidcRedirect

  layout "signed_out"

  allow_unauthenticated_access
  before_action :require_open_setup
  before_action :require_setup_code, only: [:update, :create_account]
  rate_limit to: 10, within: 10.minutes, only: :create,
    with: -> { redirect_to setup_path, alert: "Too many attempts. Try again in 10 minutes." }

  # GET /setup
  def show
    @setting = Setting.current
    render :code unless session[:setup_code_given]
  end

  # POST /setup
  def create
    if Setup.correct?(params[:setup_code])
      session[:setup_code_given] = true
      redirect_to setup_path
    else
      flash.now[:alert] = "That isn’t the code in the server’s log."
      render :code, status: :unprocessable_entity
    end
  end

  # PATCH /setup
  def update
    @setting = Setting.current
    if @setting.update_oidc(params.require(:setting).permit(:oidc_issuer, :oidc_client_id, :oidc_client_secret))
      redirect_to_provider(@setting.oidc_provider)
    else
      render :show, status: :unprocessable_entity
    end
  rescue Oidc::Provider::Error => e
    redirect_to setup_path, alert: e.message
  end

  # POST /setup/account
  def create_account
    @user = Setup.create_account(params.require(:user).permit(:username, :password, :password_confirmation))
    return sign_in(@user) if @user.persisted?

    @setting = Setting.current
    render :show, status: :unprocessable_entity
  end

  private

  def require_open_setup
    redirect_to root_path unless Setup.open?
  end

  def require_setup_code
    redirect_to setup_path unless session[:setup_code_given]
  end
end
