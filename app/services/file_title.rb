# Works out a tidy title from the name of a video's file, for one that has no title:
#
#   2.Guns.2013.1080p.BluRay.x264.YIFY.mp4          2 Guns (2013)
#   Heat 1995 Directors Cut Remastered BluRay.mkv   Heat (1995) Director's Cut
#   Moby - Porcelain (Official Video)-13EifDb4GYs   Moby - Porcelain
#
# An ugly name is better than a wrong one, so it only cuts at a year in brackets or at
# something that only a release has in its name, such as "1080p". It gives nil when there
# is neither, or nothing to tidy, and then the file's name is shown as it is.
class FileTitle
  # Like EpisodeName's, but these can run into each other: "1080pBrRip"
  RELEASE = /#{EpisodeName::RELEASE}|(?:\A|[ ._\[(-])(?:\d{3,4}p(?=[a-z])|hdrip|dvd-?r|10[ .-]?bit(?![a-z\d])).*/i
  YEAR = /(?<open>[\[({])?(?<![\p{L}\d])(?<year>(?:18|19|20)\d{2})(?![\p{L}\d])[\])}]?/

  # Which version of a film it is. People also put these before the year, but there they
  # can be part of the title, so only the plainest count.
  CUT = /director'?s[ ._-]cut|extended(?:[ ._-]tv)?(?:[ ._-](?:cut|edition))|unrated|special[ ._-]edition|theatrical[ ._-]cut/i
  EDITION = /(?<![\p{L}\d])(?:#{CUT}|(?-i:DC)|extended|uncut|theatrical|final[ ._-]cut|ultimate[ ._-](?:cut|edition)|imax|open[ ._-]matte|(?:part|cd|disc)[ ._-]?\d{1,2})(?![\p{L}\d])/i
  CUT_AT_END = /[ ._-]+[\[(]?(#{CUT})[\])]?[ ._-]*\z/i

  # Words between the year and the rest of a release that say nothing about the film
  NOISE = /\A(?:#{%w[
    limited proper repack rerip internal remaster remastered restored criterion complete custom multi dual subbed dubbed
    english french german italian spanish japanese korean chinese russian swedish danish norwegian finnish hindi nordic
    bluray remux anniversary edition
  ].join("|")})\z/i

  # YouTube's ids have 11 characters and Vimeo's are numbers. yt-dlp puts them in brackets
  # and youtube-dl put them after a dash.
  VIDEO_ID = /\s*\[([\w-]{11})\]\s*\z|(?<!\s)-([\w-]{11})\z|(?<!\s)-\d{8,10}\z/
  OFFICIAL = /\s*[\[({]official(?: music)? video[\])}]|[\s-]+official(?: music)? video\s*\z/i
  QUALITY = /\s+(?:HD|HQ|4K|[\[(](?:HD|HQ|4K)[\])])\s*\z/

  Parts = Data.define(:title, :year, :edition)

  # kind is Video#kind
  def self.parse(path, kind:) = new(path, kind).title

  # What a film's name says about it, tidy or not. For looking it up.
  def self.read(path) = new(path, "movie").read

  def initialize(path, kind)
    *folders, file = path.split("/")
    @folder = folders.last
    @name = File.basename(file.to_s, ".*")
    @kind = kind
  end

  def title
    # "Heat.1995.1080p-sample" would look like the film itself
    return if @kind == "extra" && @name.match?(VideoKind::EXTRA_FILE)

    tidy = ((@kind == "music_video") ? music_video : film).presence
    tidy unless tidy == @name
  end

  def read = found || Parts.new(words(@name), nil, nil)

  private

  def music_video
    id = @name[VIDEO_ID, 1] || @name[VIDEO_ID, 2]
    name = (id.nil? || id.match?(/[\d_]|\p{Lower}\p{Upper}/)) ? @name.sub(VIDEO_ID, "") : @name
    name.sub(QUALITY, "").gsub(OFFICIAL, "").sub(QUALITY, "").squish
  end

  def film
    return unless (film = found)

    [film.title, ("(#{film.year})" if film.year), film.edition].compact.join(" ")
  end

  # Nil if the file's name is as tidy as it gets
  def found
    file = parts(@name)
    folder = parts(@folder) if @folder
    # Often only the folder has the year, or says which cut it is
    folder = nil unless folder && same?(folder, file || Parts.new(words(@name), nil, nil))
    return unless file || folder&.year

    Parts.new(file ? file.title : words(@name), file&.year || folder&.year, file&.edition || folder&.edition)
  end

  # Nil if there's nowhere to cut
  def parts(name)
    release = name =~ RELEASE
    before = name[0...release]
    found = year_in(before, release)
    return unless release || found

    after = found ? found.post_match : ""
    # What follows the year is part of the name: "Stewart.Lee.Live.2022.Snowflake.720p"
    if found && after.gsub(EDITION, "").scan(/[\p{L}\d']+/).any? { |word| word.match?(/\p{Lower}/) && word.scan(/\p{L}/).size > 3 && !word.match?(NOISE) }
      found = nil
      after = ""
    end

    title = found ? found.pre_match : before
    edition = title[CUT_AT_END, 1] if title.sub(CUT_AT_END, "").present?
    title = title.sub(CUT_AT_END, "") if edition
    title = words(title)
    return if title.blank?

    after += name[release..] if release
    editions = [edition, *after.scan(EDITION)].compact.map { |text| name_of(text) }.uniq { |text| text.downcase }
    Parts.new(title, found && found[:year].to_i, editions.join(" ").presence)
  end

  # The last year, because a title can have one too: "1917.2019.1080p". Without brackets
  # or a release after it, it may well be the title's own: "Wonder Woman 1984".
  def year_in(text, release)
    found = nil
    text.scan(YEAR) do
      match = Regexp.last_match
      next if match[:year].to_i > Date.current.year + 1 || words(match.pre_match).blank?

      found = match if match[:open] || release
    end
    found
  end

  def name_of(edition)
    text = edition.tr("._-", " ")
    return "Director's Cut" if text.match?(/\A(?:dc|director'?s cut)\z/i)
    return "IMAX" if text.casecmp?("imax")

    text.split.map { |word| (word.casecmp?("tv") || word.match?(/\Acd\d*\z/i)) ? word.upcase : word.capitalize }.join(" ")
  end

  def same?(one, other)
    return false if one.year && other.year && one.year != other.year

    [one, other].map { |parts| parts.title.downcase.sub(/\Athe /, "").gsub(/[^\p{L}\p{N}]/, "") }.uniq.one?
  end

  # Dots and underscores stand for spaces, apart from those in "L.A." and "Mr. Robot"
  def words(text)
    text = text.gsub(/(?<![\p{L}\d])(?:\p{Lu}\.){2,}/) { |initials| "#{initials.tr(".", "\0")} " }
    text = text.sub(/[._]+\z/, "")
    text = text.strip.delete("\0").include?(" ") && !text.include?("\0") ? text.gsub(/(?<=\p{L}{2})[._](?=[\p{L}\d])/, " ") : text.tr("._", " ")
    text.tr("\0", ".").squish.gsub(/\A[-–\s]+|[-–\s\[({]+\z/, "")
  end
end
