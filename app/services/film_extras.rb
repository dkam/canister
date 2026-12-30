# Matches the extras in a library with the film they came with, by where the files are:
#
#   Heat (1995)/Heat.mkv
#   Heat (1995)/Featurettes/The Making of Heat.mkv
#   Heat (1995)/Heat-trailer.mkv
#
# In a folder that holds many films, such as "Movies", the extra's name has to start with
# the film's.
class FilmExtras
  # Which kinds of video can have extras. An unsorted library's films are "other".
  FILMS = %w[movie other].freeze

  def self.of(film)
    return Video.none unless film.library_id && FILMS.include?(film.kind)

    home = folders(film.path)
    ids = within(film.library_id, home).where(kind: "extra").pluck(:id, :path)
      .filter_map { |id, path| id if home_of(path) == home && belongs?(path, film.path, home) }
    Video.where(id: ids).order(:path)
  end

  # Nil if it isn't clear which film that is
  def self.film_of(extra)
    return unless extra.library_id && extra.kind_extra?

    home = home_of(extra.path)
    id, = within(extra.library_id, home).where(kind: FILMS, season_id: nil).order(:path).pluck(:id, :path)
      .find { |_, path| folders(path) == home && belongs?(extra.path, path, home) }
    Video.find_by(id: id) if id
  end

  # The folder that a film with this extra would be in
  def self.home_of(path)
    folders(path).take_while { |folder| !VideoKind.extras_folder?(folder) }
  end

  def self.folders(path) = path.split("/")[0..-2]

  def self.within(library_id, folders)
    videos = Video.where(library_id: library_id)
    return videos if folders.empty?

    videos.where("media_items.path LIKE ? ESCAPE '\\'", "#{Video.sanitize_sql_like(folders.join("/"))}/%")
  end

  def self.belongs?(extra, film, home)
    return true unless home.empty? || VideoKind.named?(home.last)

    File.basename(extra).downcase.start_with?(File.basename(film, ".*").downcase)
  end
  private_class_method :home_of, :folders, :within, :belongs?
end
