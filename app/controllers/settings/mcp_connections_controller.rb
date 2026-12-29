# Disconnecting Claude. It's listed on the Devices page.
class Settings::McpConnectionsController < ApplicationController
  # DELETE /settings/mcp_connections/:id
  def destroy
    connection = Current.user.mcp_connections.find(params[:id])
    connection.destroy!
    redirect_to settings_devices_path, notice: "#{connection.label} is disconnected."
  end
end
