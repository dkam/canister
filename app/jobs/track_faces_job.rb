class TrackFacesJob < ApplicationJob
  queue_as :media

  # Single streaming pass: decode + detect + track + embed, then recognise this
  # video's tracklets against the pool. Deferred tracklets (neighbours not yet
  # present) are retried by the nightly RecognizeFacesJob.
  def perform(video_id)
    video = Video.find(video_id)
    Faces::TrackService.call(video)
    Faces::RecognizeService.call(scope: video.tracklets.where(person_id: nil))
  end
end
