# Every link that works, whichever video it's to
class Settings::SharesController < ApplicationController
  before_action :set_share, only: [:update, :destroy]

  # GET /settings/shares
  def index
    @shares = Share.live.includes(video: {season: :show}).order(created_at: :desc)
  end

  # PATCH /settings/shares/:id
  # Tries again to get it ready
  def update
    @share.prepare_again if @share.failed?
    redirect_back_or_to settings_shares_path
  end

  # DELETE /settings/shares/:id
  def destroy
    @share.destroy!
    redirect_back_or_to settings_shares_path, notice: "That link no longer works."
  end

  private

  def set_share
    @share = Share.find(params[:id])
  end
end
