class SettingsController < ApplicationController
  before_action :set_setting

  def show
  end

  def update
    if @setting.update(params.require(:setting).permit(:loop_markers, :visage_enabled, :visage_url))
      redirect_to settings_path, notice: "Settings saved."
    else
      render :show, status: :unprocessable_entity
    end
  end

  private

  def set_setting
    @setting = Setting.current
  end
end
