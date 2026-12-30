# What someone did in a video
class Videos::ContributionsController < ApplicationController
  # PATCH /videos/:video_id/contributions/:person_id
  def update
    video = Video.find(params[:video_id])
    person = video.people.find(params[:person_id])
    Contribution.set_kinds(Array(params[:kinds]), person: person, video: video)
    render turbo_stream: turbo_stream.replace("person-cards", partial: "videos/person_cards", locals: {video: video.reload})
  end
end
