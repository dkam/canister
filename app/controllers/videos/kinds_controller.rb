# Whether one video is a film, TV, a music video or something else
class Videos::KindsController < ApplicationController
  # PATCH /videos/:video_id/kind
  # A blank kind goes back to working it out
  def update
    video = Video.find(params[:video_id])
    kind = params[:kind].presence
    return head :unprocessable_entity unless kind.nil? || Video.kinds.key?(kind)

    video.choose_kind(kind)
    redirect_to params[:from] == "matching" ? movies_matching_path : video
  end
end
