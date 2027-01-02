class PeopleController < ApplicationController
  before_action :set_person, only: [:show, :edit, :update]

  STRANGERS_SHOWN = 24

  # GET /people
  def index
    return list_strangers if params[:unnamed] == "true"

    @people = Person.with_attached_image.order(:name)
    # By id, because Rails can't page a search that joins the aliases when the ids are binary
    @people = @people.where(id: Person.search_for(params[:q]).ids) if params[:q].present?
    @people = @people.filter_favorites(params[:favorites] == "true") if params[:favorites].present?
    @pagy, @people = pagy(@people, limit: 48)
  end

  # GET /people/:id
  def show
    @pagy, @videos = pagy(@person.videos.includes(:studio))
    @faces = @person.saved_faces
  end

  # GET /people/:id/edit
  def edit
  end

  # PATCH /people/:id
  def update
    if @person.update(person_params)
      redirect_to @person
    else
      render :edit, status: :unprocessable_entity
    end
  end

  # GET /people/search.json?q=term
  # Has what it takes to choose between people with the same name
  def search
    people = Person.matching(params[:q]).includes(:aliases).limit(20).to_a
    videos = Contribution.where(person_id: people.map(&:id)).group(:person_id).distinct.count(:video_id)
    render json: people.map { |person|
      {id: person.id, name: person.name, note: person.note, aliases: person.aliases.map(&:name), videos: videos[person.id].to_i}
    }
  end

  # POST /people
  # Always a new person, as someone else can have the same name
  def create
    person = Person.new(name: params[:name])
    if person.save
      render json: { id: person.id, name: person.name }, status: :created
    else
      render json: { errors: person.errors.full_messages }, status: :unprocessable_entity
    end
  end

  private

  # Goes on after the last one shown, as the list gets shorter while someone answers
  def list_strangers
    strangers = Stranger.newest_first.with_faces
    strangers = strangers.older_than(params[:after]) if params[:after].present?
    strangers = strangers.limit(STRANGERS_SHOWN + 1).to_a
    @more = strangers.size > STRANGERS_SHOWN
    @strangers = strangers.first(STRANGERS_SHOWN)
    @lookalikes = Faces::Lookalikes.call(@strangers)
  end

  def set_person
    @person = Person.find(params[:id])
  end

  # The members are in the form even while they're hidden. Without this, new ones would
  # be made for a group that isn't one.
  def person_params
    permitted = params.require(:person).permit(:name, :note, :alias_names, :kind, member_choices: [])
    (permitted.fetch(:kind, @person.kind) == "group") ? permitted : permitted.except(:member_choices)
  end
end
