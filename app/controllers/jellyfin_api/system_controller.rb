class JellyfinApi::SystemController < JellyfinApi::BaseController
  skip_before_action :require_device, only: [:public_info, :ping]

  # GET /jellyfin/System/Info/Public
  # The first thing an app asks, to see that this is a server it can talk to
  def public_info
    render json: details
  end

  def info
    render json: details
  end

  def ping
    render json: JellyfinApi::PRODUCT.to_json
  end

  private

  def details
    {
      LocalAddress: "#{request.base_url}/jellyfin",
      ServerName: "Canister",
      Version: JellyfinApi::VERSION,
      ProductName: JellyfinApi::PRODUCT,
      Id: JellyfinApi::Guid.server,
      StartupWizardCompleted: true
    }
  end
end
