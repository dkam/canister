# Makes two people one, for when the same person turns up twice. The one kept gets
# everything the other had, including their name as an alias. This can't be undone.
class PersonMerger
  # Only used where the person kept has nothing
  DETAILS = %w[name note url twitter instagram birthdate ethnicity country eye_color height measurements fake_tits
    career_length tattoos piercings].freeze

  def self.call(...) = new(...).call

  def initialize(from:, into:)
    raise ArgumentError, "can't merge someone into themselves" if from == into

    @from = from
    @into = into
  end

  def call
    picture = picture_to_copy

    Person.transaction do
      move_names_and_details
      move_contributions
      @from.faces.update_all(person_id: @into.id)
      @into.video_markers |= @from.video_markers
      @into.galleries |= @from.galleries
      @into.groups |= @from.groups - [@into]
      @into.members |= @from.members - [@into]

      # Read again, so that it doesn't take what has just moved with it
      Person.find(@from.id).destroy!
    end

    @into.image.attach(picture) if picture
    @into.reload
  end

  private

  def move_names_and_details
    names = [@from.name, *@from.aliases.map(&:name)]
    DETAILS.each { |detail| @into[detail] = @from[detail] if @into[detail].blank? }
    @into.kind = :group if @from.kind_group?
    @into.favorite ||= @from.favorite
    @into.add_aliases(names)
    @into.save!
  end

  # Both can be in the same video, and have done the same thing in it
  def move_contributions
    theirs = @from.contributions.group_by(&:video_id)
    Video.where(id: theirs.keys).find_each do |video|
      kinds = theirs[video.id] + @into.contributions.where(video: video).to_a
      Contribution.set_kinds(kinds.filter_map(&:kind), person: @into, video: video)
    end
  end

  # A copy, as the original is deleted along with the person
  def picture_to_copy
    return if @into.image.attached? || !@from.image.attached?

    {io: StringIO.new(@from.image.download), filename: @from.image.filename.to_s, content_type: @from.image.content_type}
  end
end
