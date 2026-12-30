class LibrariesController < ApplicationController
  before_action :set_library, only: [:show, :edit, :update, :destroy, :scan, :stop_scan]

  def index
    @libraries = Library.visible.includes(:latest_scan).order(:name)
    @pagy, @libraries = pagy(@libraries)
    @jellyfin_servers = JellyfinServer.order(:name)
  end

  def show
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

  # DELETE /libraries/:id/scan
  def stop_scan
    @library.latest_scan&.stop
    redirect_back_or_to @library, notice: "Stopped scanning #{@library.name}."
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
    permitted = params.require(:library).permit(:name, :path, :bucket, :folder, :kind, :read_only, :scan_images, :find_shows, :seek_previews, :clips_library_id, :default_video_kind, :username, :password, :endpoint, :region, :direct_links, folder_kinds: [:path, :kind])
    permitted.delete(:password) if permitted[:password].blank?
    # Where a Jellyfin library is comes from its server, and it can't become another kind
    permitted = permitted.slice(:name, :seek_previews, :default_video_kind, :folder_kinds) if @library&.kind_jellyfin?

    if (folders = permitted.delete(:folder_kinds))
      permitted[:folder_kinds] = folders.reject { |row| row[:path].blank? }.to_h { |row| [row[:path], row[:kind].to_s] }
    end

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
