# Whether the signed-in user has seen a video, when they say so themselves
class Videos::WatchedController < ApplicationController
  before_action :set_video

  # POST /videos/:video_id/watched
  def create
    Current.user.watch_of(@video).mark_finished
    redirect_to @video, status: :see_other
  end

  # DELETE /videos/:video_id/watched
  def destroy
    Current.user.watches.where(video: @video).delete_all
    redirect_to @video, status: :see_other
  end

  private

  def set_video
    @video = Video.find(params[:video_id])
  end
end
