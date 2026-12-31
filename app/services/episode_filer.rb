# Puts a library's videos in their shows and seasons as a scan finds them, from what
# the library's backend says about each (Library::Backend#episode). Keep one for the
# whole scan, because it remembers the shows it has looked up.
class EpisodeFiler
  def initialize(library)
    @library = library
    @shows = {}
    @seasons = {}
  end

  # When copies of a video disagree about where it belongs, its main copy decides
  def file(video, path)
    # A clip from an episode is often named after it
    return if video.made_from_marker? || (video.episode_chosen? && video.season_id) || (video.kind_chosen? && !video.kind_tv?)

    episode = @library&.backend&.episode(path) or return
    main = video.library_id == @library.id && video.path == path
    return if video.season_id && !main
    return take_out(video, episode) unless finds_shows?(video, path)

    show = show_for(episode)
    season = season_for(show, episode)
    video.assign_attributes(season: season, episode_number: episode.number, last_episode_number: episode.last_number)
    if @library.kind_jellyfin?
      # Before there were shows, a title had to say which one it was from
      video.title = episode.title if video.title.presence == episode.former_title
    elsif video.title == episode.title
      # Video#parsed_title has what the file calls it
      video.title = nil
    end
    save(video, season)
  end

  # Makes an episode an ordinary video again
  def take_out(video, episode = @library&.backend&.episode(video.path))
    return unless video.season_id

    video.assign_attributes(season: nil, episode_number: nil, last_episode_number: nil, episode_chosen: false)
    video.title = nil if episode && video.title == episode.title && !@library.kind_jellyfin?
    save(video, nil)
  end

  private

  # A music video can be called "Band 1x02", and a clip be named after its episode, unless
  # somebody has said that it's TV
  def finds_shows?(video, path)
    return true if @library.kind_jellyfin?

    @library.find_shows? && (video.kind_chosen? || !%w[music_video clip].include?(VideoKind.from(path: path, library: @library)))
  end

  def save(video, season)
    return unless video.changed?

    left = video.season_id_was && Season.find_by(id: video.season_id_was)
    video.save!
    left&.remove_if_empty unless left == season
  end

  def show_for(episode)
    known = @shows[episode.show_id]
    return known if known && Show.exists?(known.id)

    @shows[episode.show_id] = find_or_create_show(episode).tap do |show|
      missing = episode.show[:pictures].reject { |name| show.public_send(name).attached? }
      FetchShowPicturesJob.perform_later(show.id) if missing.any?
    end
  end

  # In a transaction, so that scans of two libraries can't both create it
  def find_or_create_show(episode)
    details = episode.show.except(:pictures)
    Show.transaction do
      source = ShowSource.find_or_initialize_by(jellyfin_server: @library.jellyfin_server, external_id: episode.show_id)
      show = source.show || Show.matching(**details.except(:details)) || Show.new
      # Only what's missing, so nothing typed here is lost
      details.each { |name, value| show[name] = value if show[name].blank? }
      show.save! if show.changed?
      source.update!(show: show)
      show
    end
  end

  def season_for(show, episode)
    known = @seasons[[show.id, episode.season_number]]
    return known if known && Season.exists?(known.id)

    @seasons[[show.id, episode.season_number]] = Season.transaction do
      show.seasons.find_or_create_by!(number: episode.season_number)
    end
  end
end
