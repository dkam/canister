# Fetches a show's poster and backdrop, each from the first of its servers that has one
class FetchShowPicturesJob < ApplicationJob
  queue_as :media

  # What Jellyfin calls each, and how wide it needs to be
  PICTURES = {poster: ["Primary", 640], backdrop: ["Backdrop", 1920]}.freeze

  def perform(show_id)
    show = Show.find_by(id: show_id) or return

    PICTURES.each do |name, (type, width)|
      attachment = show.public_send(name)
      next if attachment.attached?

      picture = fetch(show, type, width) or next
      attachment.attach(io: StringIO.new(picture), filename: "#{name}.jpg", content_type: "image/jpeg")
    end
  end

  private

  def fetch(show, type, width)
    show.sources.where.not(jellyfin_server: nil).includes(:jellyfin_server).each do |source|
      picture = source.jellyfin_server.client.image(source.external_id, type, width: width)
      return picture if picture
    rescue Jellyfin::Error => e
      Rails.logger.warn("Couldn't fetch the #{type.downcase} of #{show.title}: #{e.message}")
    end
    nil
  end
end
