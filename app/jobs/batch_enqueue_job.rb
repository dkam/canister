class BatchEnqueueJob < ApplicationJob
  queue_as :default

  KINDS = %w[previews sprites probes faces thumbnails].freeze

  def perform(kind)
    case kind
    when "previews"
      missing_attachment(Video, :preview_clip).find_each { |v| GeneratePreviewJob.perform_later(v.id) }
    when "sprites"
      missing_attachment(Video, :sprite_image).find_each { |v| GenerateSpriteJob.perform_later(v.id) }
    when "probes"
      Video.where(duration: nil).find_each { |v| ProbeVideoJob.perform_later(v.id) }
    when "faces"
      videos_without_tracklets.find_each { |v| TrackFacesJob.perform_later(v.id) }
    when "thumbnails"
      missing_attachment(Image, :thumbnail).find_each { |i| GenerateThumbnailJob.perform_later(i.id) }
    else
      raise ArgumentError, "Unknown batch kind: #{kind}"
    end
  end

  private

  # Ids are stored as blob(16) but ActiveStorage::Attachment.record_id is varchar,
  # so SQLite join/subquery comparisons silently fail to match. Round-trip the IDs
  # through Ruby — AR's custom UUID type re-encodes each string to blob.
  def missing_attachment(klass, name)
    attached_ids = ActiveStorage::Attachment.where(record_type: klass.polymorphic_name, name: name).pluck(:record_id)
    klass.where.not(id: attached_ids)
  end

  def videos_without_tracklets
    tracklet_video_ids = Tracklet.distinct.pluck(:video_id)
    Video.where.not(id: tracklet_video_ids)
  end
end
