# Jellyfin servers that Canister is signed in to, and which of their libraries it shows
class JellyfinServersController < ApplicationController
  before_action :set_server, except: [:new, :create]

  # GET /libraries/jellyfin/new
  def new
  end

  # POST /libraries/jellyfin
  # Finds the server. Signing in is the next step, on its page.
  def create
    server = JellyfinServer.at(params[:address])
    server.save!
    redirect_to jellyfin_server_path(server)
  rescue Jellyfin::Error => e
    flash.now[:alert] = e.message
    render :new, status: :unprocessable_entity
  end

  # GET /libraries/jellyfin/:id
  def show
    @code = quick_connect["code"] unless @server.signed_in?
    @available = @server.available_libraries if @server.signed_in?
  rescue Jellyfin::Error => e
    @problem = e.message
  end

  # PATCH /libraries/jellyfin/:id
  # Adds the libraries that were ticked
  def update
    chosen = Array(params[:view_ids])
    added = @server.available_libraries.filter_map do |id, name|
      next if chosen.exclude?(id) || Library.exists?(path: @server.library_path(id))

      @server.add_library(id, name).tap(&:scan)
    end
    redirect_to jellyfin_server_path(@server),
      notice: added.any? ? "Added #{added.map(&:name).to_sentence}. Scan queued." : "Tick a library to add it."
  rescue Jellyfin::Error => e
    redirect_to jellyfin_server_path(@server), alert: e.message
  end

  # POST /libraries/jellyfin/:id/sign_in
  def sign_in
    @server.sign_in(params[:username].to_s.strip, params[:password].to_s)
    redirect_to jellyfin_server_path(@server), notice: "Signed in to #{@server.name}."
  rescue Jellyfin::Unauthorized
    redirect_to jellyfin_server_path(@server), alert: "The server didn’t accept that username and password."
  rescue Jellyfin::Error => e
    redirect_to jellyfin_server_path(@server), alert: e.message
  end

  # POST /libraries/jellyfin/:id/quick_connect
  # Asks for a code, then once it's been approved, signs in with it
  def quick_connect_step
    if params[:approved] && quick_connect["secret"]
      if @server.finish_quick_connect(quick_connect["secret"])
        session.delete(:quick_connect)
        return redirect_to jellyfin_server_path(@server), notice: "Signed in to #{@server.name}."
      end
      return redirect_to jellyfin_server_path(@server), alert: "That code hasn’t been approved yet."
    end

    code, secret = @server.client.start_quick_connect
    session[:quick_connect] = {"server" => @server.id, "code" => code, "secret" => secret}
    redirect_to jellyfin_server_path(@server)
  rescue Jellyfin::Error => e
    session.delete(:quick_connect)
    redirect_to jellyfin_server_path(@server), alert: e.message
  end

  # DELETE /libraries/jellyfin/:id
  def destroy
    if @server.libraries.any?
      redirect_to jellyfin_server_path(@server), alert: "Delete its libraries first."
    else
      @server.sign_out
      @server.destroy!
      redirect_to libraries_path, notice: "Removed #{@server.name}."
    end
  end

  private

  def set_server
    @server = JellyfinServer.find(params[:id])
  end

  # The code being waited on for this server, if any
  def quick_connect
    waiting = session[:quick_connect]
    (waiting && waiting["server"] == @server.id) ? waiting : {}
  end
end
