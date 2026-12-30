# The links to one video, and making another
class Videos::SharesController < ApplicationController
  before_action :set_video

  # GET /videos/:video_id/shares
  def index
    @share = Share.new(title: @video.full_title)
  end

  # POST /videos/:video_id/shares
  def create
    @share = @video.shares.new(params.require(:share).permit(:title, :lasts))
    if @share.save
      redirect_to video_shares_path(@video)
    else
      render :index, status: :unprocessable_entity
    end
  end

  private

  def set_video
    @video = Video.find(params[:video_id])
  end
end
