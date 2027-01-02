# Who is watching or downloading what. The page asks again every few seconds.
class Settings::ActivitiesController < ApplicationController
  # GET /settings/activity
  def show
    @activity = Activity.new
  end
end
