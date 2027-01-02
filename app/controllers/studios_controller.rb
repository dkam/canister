class StudiosController < ApplicationController
  before_action :set_studio, only: :show

  # GET /studios
  def index
    @studios = Studio.with_attached_image.order(:name)
    @studios = @studios.search_for(params[:q]) if params[:q].present?
    @pagy, @studios = pagy(@studios)
  end

  # GET /studios/:id
  def show
    @pagy, @videos = pagy(@studio.videos.includes(:people), limit: 24)
  end

  # POST /studios
  def create
    studio = Studio.named(params[:name])
    if studio.persisted?
      render json: {id: studio.id, name: studio.name}, status: :created
    else
      render json: {errors: studio.errors.full_messages}, status: :unprocessable_entity
    end
  end

  # GET /studios/search.json?q=term
  def search
    studios = Studio.order(:name)
    studios = studios.search_for(params[:q]) if params[:q].present?
    render json: studios.limit(20).map { |studio| {id: studio.id, name: studio.name} }
  end

  private

  def set_studio
    @studio = Studio.find(params[:id])
  end
end
