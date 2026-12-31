# Fetches a show's poster and backdrop, each from the first of its servers that has one, or
# else from TMDB
class FetchShowPicturesJob < ApplicationJob
  queue_as :media

  retry_on Tmdb::Error, wait: :polynomially_longer, attempts: 5

  # What Jellyfin calls each, how wide it needs to be, and TMDB's nearest size
  PICTURES = {poster: ["Primary", 640, "w500"], backdrop: ["Backdrop", 1920, "w1280"]}.freeze
  TYPES = %w[image/jpeg image/png image/webp].freeze

  def perform(show_id)
    show = Show.find_by(id: show_id) or return

    changed = PICTURES.map { |name, (type, width, size)| update(show, name, type, width, size) }
    Turbo::StreamsChannel.broadcast_refresh_to(show) if changed.any?
  end

  private

  # Whether it's a different picture now
  def update(show, name, type, width, size)
    attachment = show.public_send(name)
    path = show.tmdb&.dig(name.to_s)
    # A picture of TMDB's says where it's from, because it goes when the match does
    from = attachment.blob.metadata["tmdb"] if attachment.attached?
    return if attachment.attached? && (from.nil? || from == path)

    picture = from_server(show, type, width)
    return attachment.attach(io: StringIO.new(picture), filename: "#{name}.jpg", content_type: "image/jpeg") if picture

    client = Setting.current.tmdb
    picture = client.image(path, size) if path && client
    content_type = Marcel::MimeType.for(StringIO.new(picture)) if picture
    if TYPES.include?(content_type)
      attachment.attach(io: StringIO.new(picture), filename: "#{name}#{File.extname(path)}", content_type: content_type, metadata: {"tmdb" => path})
    elsif from
      attachment.purge
      true
    end
  end

  def from_server(show, type, width)
    show.sources.where.not(jellyfin_server: nil).includes(:jellyfin_server).each do |source|
      picture = source.jellyfin_server.client.image(source.external_id, type, width: width)
      return picture if picture
    rescue Jellyfin::Error => e
      Rails.logger.warn("Couldn't fetch the #{type.downcase} of #{show.title}: #{e.message}")
    end
    nil
  end
end
