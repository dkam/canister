# The signed-in user's place in a video
class Videos::WatchesController < ApplicationController
  before_action :set_video

  # PUT /videos/:id/watch
  def update
    position = Float(params[:position], exception: false)
    return head :unprocessable_entity unless position&.finite? && position >= 0

    Current.user.watch_of(@video).reached(position)
    head :no_content
  end

  # DELETE /videos/:id/watch
  # Forgets the place, but not that it has been watched before
  def destroy
    Current.user.watches.where(video: @video).update_all(position: 0)
    redirect_back fallback_location: root_path, status: :see_other
  end

  private

  def set_video
    @video = Video.find(params[:video_id])
  end
end
