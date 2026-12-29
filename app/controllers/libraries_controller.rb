class LibrariesController < ApplicationController
  include MediaSorting

  before_action :set_library, only: [:show, :edit, :update, :destroy, :scan]

  def index
    @libraries = Library.visible.order(:name)
    @pagy, @libraries = pagy(@libraries)
  end

  def show
    videos = @library.videos.includes(:people, :studio)
    videos = apply_sort(videos)
    @pagy, @videos = pagy(videos, limit: 24)
  end

  def new
    @library = Library.new
  end

  def create
    @library = Library.new(library_params)
    auto_detect_kind(@library)
    if @library.save
      @library.scan
      redirect_to @library, notice: "Library created. Scan queued."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    @library.assign_attributes(library_params)
    auto_detect_kind(@library)
    if @library.save
      redirect_to @library, notice: "Library updated."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    @library.destroy_async!
    redirect_to libraries_path, notice: "Library deletion queued."
  end

  def scan
    @library.scan
    redirect_to @library, notice: "Scan queued for #{@library.name}."
  end

  def detect_kind
    detector = Library::KindDetector.new(
      params[:path],
      username: params[:username],
      password: params[:password]
    )
    render json: { kind: detector.detect }
  end

  private

  def set_library
    @library = Library.find(params[:id])
  end

  def library_params
    permitted = params.require(:library).permit(:name, :path, :bucket, :folder, :kind, :read_only, :scan_images, :clips_library_id, :default_video_kind, :username, :password, :endpoint, :region)
    permitted.delete(:password) if permitted[:password].blank?

    bucket, folder = permitted.delete(:bucket), permitted.delete(:folder)
    permitted[:path] = Library.s3_path(bucket, folder) if bucket
    permitted
  end

  def auto_detect_kind(library)
    return unless library.kind.blank? || library.kind == "auto"
    return if library.path.blank?

    library.kind = Library::KindDetector.new(
      library.path,
      username: library.username,
      password: library.password
    ).detect
  end
end
