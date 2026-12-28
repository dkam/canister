class FacesController < ApplicationController
  include NamesFaces

  before_action :set_face

  # PATCH /faces/:id
  def update
    name_faces([@face], video: @face.video) do |person|
      [turbo_stream.replace(@face, partial: "videos/frame_faces/named", locals: {face: @face, person: person})]
    end
  end

  # DELETE /faces/:id — for a face saved to the wrong person
  def destroy
    @face.destroy!
    render turbo_stream: turbo_stream.remove(@face)
  end

  # POST /faces/:id/ask_visage
  def ask_visage
    ask_visage_about(@face, form_url: face_path(@face), target: helpers.dom_id(@face, :visage))
  end

  private

  def set_face
    @face = Face.find(params[:id])
  end
end
