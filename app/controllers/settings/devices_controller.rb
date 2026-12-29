# The apps connected through the Jellyfin API, and connecting another. Claude is here too.
class Settings::DevicesController < ApplicationController
  # GET /settings/devices
  def index
    @devices = Current.user.devices.connected.order(created_at: :desc)
    @mcp_connections = Current.user.mcp_connections.connected.order(created_at: :desc)
  end

  # POST /settings/devices
  # The code an app is showing
  def create
    if (device = Device.approve(params[:code], user: Current.user))
      redirect_to settings_devices_path, notice: "#{device.label} is connected."
    else
      redirect_to settings_devices_path, alert: "No app is showing that code. Codes last 10 minutes, so check that it hasn’t changed."
    end
  end

  # DELETE /settings/devices/:id
  def destroy
    device = Current.user.devices.find(params[:id])
    device.destroy!
    redirect_to settings_devices_path, notice: "#{device.label} is disconnected."
  end
end
