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

  # Each episode as its versions, the best first. Different files of one episode are
  # separate videos. Episodes without a number can't be compared, so stand alone.
  def episode_versions
    episodes.includes(:library).group_by { |video| video.episode_number || video.id }.values
      .map { |versions| versions.sort_by { |video| [-video.height.to_i, video.id] } }
      .sort_by { |(video, *)| [video.episode_number || Float::INFINITY, video.date || Date::Infinity.new, video.id] }
  end

  # Goes with its last episode, and the show with its last season
  def remove_if_empty
    return if episodes.exists?

    destroy!
    show.destroy! unless show.seasons.exists?
  end
end
