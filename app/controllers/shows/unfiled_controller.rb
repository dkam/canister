# TV that isn't in a show, for somebody to say which episode each video is
class Shows::UnfiledController < ApplicationController
  # GET /tv/unfiled
  def index
    @pagy, @videos = pagy(Video.unfiled.includes(:library).order(:library_id, :path, :id), limit: 50)
  end
end
