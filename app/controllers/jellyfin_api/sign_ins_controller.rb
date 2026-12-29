# Connecting an app. Quick Connect shows a code to type into Canister under Settings,
# so it works however people sign in. A username and password work if there is one.
class JellyfinApi::SignInsController < JellyfinApi::BaseController
  skip_before_action :require_device, except: :destroy
  rate_limit to: 10, within: 5.minutes, only: [:initiate, :with_password], with: -> { head :too_many_requests }

  def enabled
    render json: true
  end

  # POST /jellyfin/QuickConnect/Initiate
  def initiate
    device = Device.ask(name: client["device"], app: client["client"])
    render json: waiting(device, secret: device.secret)
  end

  # GET /jellyfin/QuickConnect/Connect?secret=
  # Asked every few seconds until the code is approved
  def status
    device = Device.waiting_with(query["secret"]) or return head(:not_found)
    render json: waiting(device, secret: query["secret"])
  end

  # POST /jellyfin/Users/AuthenticateWithQuickConnect
  def with_code
    device = Device.waiting_with(body["secret"])
    return head :unauthorized unless device&.approved?

    render json: connected(device)
  end

  # POST /jellyfin/Users/AuthenticateByName
  def with_password
    user = User.authenticate_by(username: body["username"].to_s, password: body["pw"].to_s)
    return head :unauthorized unless user

    render json: connected(user.devices.new(name: client["device"], app: client["client"]))
  end

  # POST /jellyfin/Sessions/Logout
  def destroy
    @device.destroy!
    head :no_content
  end

  private

  def waiting(device, secret:)
    {
      Authenticated: device.approved?,
      Secret: secret,
      Code: device.code.to_s,
      DeviceName: device.name,
      AppName: device.app,
      DateAdded: device.created_at.utc.iso8601(7)
    }
  end

  def connected(device)
    token = device.connect!
    {
      User: JellyfinApi::Presenter.user(device.user),
      AccessToken: token,
      ServerId: JellyfinApi::Guid.server
    }
  end
end
