# A season of a show. Number 0 holds the specials, and nil the episodes that nobody has
# put in a season.
class Season < ApplicationRecord
  belongs_to :show
  has_many :episodes, class_name: "Video", dependent: :nullify

  validates :number, uniqueness: {scope: :show_id}

  def specials? = number == 0

  def label
    return "Specials" if specials?

    number ? "Season #{number}" : "Other episodes"
  end

  # What stands for it in an address
  def param = number&.to_s || "other"

  # What TMDB says about the episodes with these numbers. A file can hold several.
  def tmdb_episodes(first, last = nil)
    return [] unless tmdb && first

    tmdb["episodes"].select { |episode| episode["number"].between?(first, last || first) }
  end

  # TMDB's title for them, nil if it only has a number. "Exodus (1)" and "Exodus (2)" in
  # one file are "Exodus".
  def tmdb_title(first, last = nil)
    titles = tmdb_episodes(first, last).map { |episode| episode["title"].to_s }
    titles = titles.map { |title| title.sub(/\s*\((?:part )?\d+\)\z/i, "") }.uniq if titles.many?
    titles.join(" / ") if titles.any? && titles.none? { |title| title.match?(ShowMatcher::UNTITLED) }
  end

  # A name of its own, such as "Book One: Water"
  def tmdb_name
    name = tmdb&.dig("title")
    name unless name.blank? || name.match?(/\A(?:season|series) \d+\z|\Aspecials\z/i)
  end

  # Each episode as its versions, the best first. Different files of one episode are
  # separate videos. Episodes without a number can't be compared, so stand alone.
  def episode_versions(among = Video.all)
    among.where(season_id: id).includes(:library).each { |video| video.association(:season).target = self }.group_by { |video| video.episode_number || video.id }.values
      .map { |versions| Video.best_first(versions) }
      .sort_by { |(video, *)| [video.episode_number || Float::INFINITY, video.date || Date::Infinity.new, video.id] }
  end

  # In order, so that Continue watching goes on from the last of them
  def mark_watched(user)
    seen = user.watches.finished.where(video_id: episodes.select(:id)).pluck(:video_id).to_set
    transaction do
      episode_versions.each { |(video, *)| user.watch_of(video).mark_finished unless seen.include?(video.id) }
    end
  end

  def mark_unwatched(user)
    user.watches.where(video_id: episodes.select(:id)).delete_all
  end

  # Goes with its last episode, and the show with its last season
  def remove_if_empty
    return if episodes.exists?

    destroy!
    show.destroy! unless show.seasons.exists?
  end
end
