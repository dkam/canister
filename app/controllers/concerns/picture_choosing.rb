# Picks the frame that stands for a video or a marker, or goes back to the usual one
module PictureChoosing
  # Asking for the very end finds no frame
  END_MARGIN = 0.25

  # POST. Takes the time in seconds.
  def create
    at = [params.require(:at).to_f, 0].max
    at = [at, [video.duration.to_f - END_MARGIN, 0].max].min if video.duration
    record.update!(picture_seconds: at.round(3))
    head :accepted
  end

  # DELETE
  def destroy
    record.update!(picture_seconds: nil)
    redirect_back_or_to page, status: :see_other
  end
end
