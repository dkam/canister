# Fetches a film's poster and backdrop from TMDB, and replaces the ones it has
class FetchMoviePicturesJob < ApplicationJob
  queue_as :default
  queue_with_priority 5

  retry_on Tmdb::Error, wait: :polynomially_longer, attempts: 5

  # TMDB makes pictures in a few sizes only
  SIZES = {poster: "w500", backdrop: "w1280"}.freeze
  TYPES = %w[image/jpeg image/png image/webp].freeze

  def perform(movie_id)
    client = Setting.current.tmdb or return
    movie = Movie.find(movie_id)

    SIZES.each do |name, size|
      path = movie["#{name}_path"]
      picture = client.image(path, size) if path
      type = Marcel::MimeType.for(StringIO.new(picture)) if picture
      next movie.public_send(name).purge unless TYPES.include?(type)

      movie.public_send(name).attach(io: StringIO.new(picture), filename: "#{name}#{File.extname(path)}", content_type: type)
    end
    movie.reload.videos.each(&:broadcast_poster)
  end
end
