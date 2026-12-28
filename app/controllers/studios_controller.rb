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

  private

  def set_studio
    @studio = Studio.find(params[:id])
  end
end
