# Works out which episode a file is from its path in the library, such as
#
#   Lost (2004)/Season 1/Lost - S01E02 - Tabula Rasa.mkv
#   Lost.S01E02.Tabula.Rasa.1080p.WEB-DL.mkv
#   Lost/Season 1/02 Tabula Rasa.mkv
#   Lost/1e02-Tabula Rasa.mkv
class EpisodeName
  NUMBERED = [
    /(?<![A-Za-z\d])S(?<season>\d{1,4})[ ._-]?E(?<number>\d{1,4})(?<more>(?:-?E\d{1,4})+|-\d{1,3}(?![\dpi]))?(?![A-Za-z\d])/i,
    /(?<![A-Za-z\d])(?<season>\d{1,2})x(?<number>\d{2,3})(?<more>-\d{2,3}(?![\dpi]))?(?![A-Za-z\d])/i,
    # Only at the start, because ids have the likes of "-4e12-" in them
    /\A(?<season>\d{1,2})e(?<number>\d{2,3})(?<more>(?:-?e\d{2,3})+|-\d{2,3}(?![\dpi]))?(?![A-Za-z\d])/i
  ].freeze
  # Enough for a file in a season's folder
  NUMBER_FIRST = /\A(?:episode|ep|e)?[ ._-]*(?<number>\d{1,3})(?<more>)(?![A-Za-z\d])/i

  SEASON_FOLDER = /\A(?:(?<show>.+?)[ ._-]+)?(?:season|series)[ ._-]*(?<season>\d{1,4})(?!\d)/i
  SHORT_SEASON_FOLDER = /\AS(?<season>\d{1,2})\z/i
  SPECIALS_FOLDER = /\Aspecials?\z/i
  # Samples and trailers often carry the number of an episode. So do extras, whose folders
  # VideoKind knows.
  SAMPLE = /[ ._-](?:sample|trailer)\z/i

  # What people who share files put after the title
  RELEASE = /(?:\A|[ ._\[(-])(?:\d{3,4}[pi]|4k|uhd|web-?(?:dl|rip)|blu-?ray|b[dr]rip|hdtv|dvdrip|[xh][ .]?26[45]|hevc|xvid)(?![A-Za-z\d]).*/i
  SEASON_PACK = /[ ._-]S\d{1,2}(?![A-Za-z\d]).*/i
  YEAR = /\s*\((\d{4})\)\s*\z/
  ID = /\s*[\[{(](tvdb|tmdb|imdb)(?:id)?[-=](\w+)[\]})]/i

  # A Library::Backend::Episode, or nil if it doesn't look like one. The library's name
  # is for one that holds a single show.
  def self.parse(path, library_name: nil) = new(path, library_name).episode

  # What the file calls the episode, nil if it doesn't look like one
  def self.title(path) = (parse(path, library_name: "TV")&.title if path.present?)

  def initialize(path, library_name)
    *@folders, file = path.split("/")
    @name = File.basename(file, ".*")
    @library_name = library_name
  end

  def episode
    return if @name.match?(SAMPLE) || @folders.any? { |folder| VideoKind.extras_folder?(folder) }

    found = NUMBERED.lazy.filter_map { |pattern| @name.match(pattern) }.first
    found ||= @name.match(NUMBER_FIRST) if season_folder
    return unless found

    show = show_named(show_name(found.pre_match)) or return
    number = found[:number].to_i
    last = found[:more].to_s.scan(/\d+/).last.to_i
    Library::Backend::Episode.new(
      show_id: key(show), show: show,
      season_number: found.names.include?("season") ? found[:season].to_i : season_folder[:number],
      number: number, last_number: (last if last > number),
      title: words(found.post_match.sub(RELEASE, "")).presence || "Episode #{number}", former_title: nil
    )
  end

  private

  # The folder a season is in, as its number and what it says about the show
  def season_folder
    return @season_folder if defined?(@season_folder)

    folder = @folders.last.to_s
    @season_folder = if (found = folder.match(SEASON_FOLDER) || folder.match(SHORT_SEASON_FOLDER))
      {number: found[:season].to_i, show: found.names.include?("show") ? found[:show] : nil}
    elsif folder.match?(SPECIALS_FOLDER)
      {number: 0}
    end
  end

  # A folder that holds seasons is named after the show. Otherwise the file says which
  # it is, or else the folder it's in.
  def show_name(before)
    names = if season_folder
      [@folders[-2], season_folder[:show], before]
    else
      [before, @folders.last]
    end
    [*names, @library_name].find { |name| words(name).present? }
  end

  # What a new Show would start with
  def show_named(name)
    return unless name

    ids = name.scan(ID).to_h { |database, id| [:"#{database.downcase}_id", id] }
    title = words(name.gsub(ID, "").sub(SEASON_PACK, "").sub(RELEASE, ""))
    year = title[YEAR, 1]
    title = title.sub(YEAR, "") if year && title.sub(YEAR, "").present?
    return if title.blank?

    {title: title, details: nil, date: (Date.new(year.to_i) if year), tvdb_id: nil, tmdb_id: nil, imdb_id: nil, **ids, pictures: []}
  end

  # The same for names that only differ in capitals and punctuation
  def key(show)
    [show[:title].downcase.delete("'’.").gsub(/[^\p{L}\p{N}]+/, " ").strip, show[:date]&.year].compact.join(" ")
  end

  # Dots and underscores stand for spaces in a name that has none
  def words(text)
    text = text.to_s
    text = text.tr("._", " ") unless text.strip.include?(" ")
    text.gsub(/\[[^\]]*\]\s*\z/, "").squish.gsub(/\A[-–_. ]+|[-–_ ]+\z/, "")
  end
end
