# Fetches a show's poster from the first of its servers that has one
class FetchPosterJob < ApplicationJob
  queue_as :media

  WIDTH = 640

  def perform(show_id)
    show = Show.find_by(id: show_id)
    return if show.nil? || show.poster.attached?

    show.sources.includes(:jellyfin_server).each do |source|
      picture = source.jellyfin_server.client.image(source.external_id, "Primary", width: WIDTH) or next
      return show.poster.attach(io: StringIO.new(picture), filename: "poster.jpg", content_type: "image/jpeg")
    rescue Jellyfin::Error => e
      Rails.logger.warn("Couldn't fetch the poster of #{show.title}: #{e.message}")
    end
  end
end
