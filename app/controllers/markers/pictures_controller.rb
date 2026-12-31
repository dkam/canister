class Markers::PicturesController < ApplicationController
  include PictureChoosing

  private

  def record = @record ||= VideoMarker.find(params[:marker_id])

  def video = record.video

  def page = marker_path(record)
end
