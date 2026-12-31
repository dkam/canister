# The key for The Movie Database. Nothing is sent there until there's one.
class Settings::TmdbController < ApplicationController
  before_action :set_setting

  # PATCH /settings/tmdb
  def update
    if @setting.update_tmdb_key(params.require(:setting)[:tmdb_key])
      Video.look_for_movies
      Show.look_up
      redirect_to settings_path, notice: "Key saved. Canister is looking up your films and shows."
    else
      # The page is about the settings as they are
      @setting.restore_attributes
      render "settings/show", status: :unprocessable_entity
    end
  end

  # DELETE /settings/tmdb
  def destroy
    @setting.update!(tmdb_key: nil)
    redirect_to settings_path, notice: "Key removed. Nothing more is sent to TMDB.", status: :see_other
  end

  private

  def set_setting
    @setting = Setting.current
  end
end
