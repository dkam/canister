class Videos::PicturesController < ApplicationController
  include PictureChoosing

  private

  def record = @record ||= Video.find(params[:video_id])
  alias_method :video, :record

  def page = video_path(video)
end
