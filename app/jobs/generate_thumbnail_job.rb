class GenerateThumbnailJob < ApplicationJob
  include WaitsForLibrary

  queue_as :media

  # A damaged file won't get better by retrying. The next scan tries it again.
  discard_on(Vips::Error) do |job, error|
    Rails.logger.warn("No thumbnail for image #{job.arguments.first}: #{error.message}")
  end

  def perform(image_id)
    image = Image.find(image_id)
    ThumbnailService.generate(image)
    image.broadcast_thumbnail_refresh
  end
end
