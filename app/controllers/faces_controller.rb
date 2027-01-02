class FacesController < ApplicationController
  include NamesFaces

  before_action :set_face

  # PATCH /faces/:id
  def update
    name_faces([@face], record: @face) do |person|
      [turbo_stream.replace(@face, partial: "videos/frame_faces/named", locals: {face: @face, person: person}), *people_streams(@face.video)]
    end
  end

  # DELETE /faces/:id — for a face saved to the wrong person
  def destroy
    @face.destroy!
    render turbo_stream: turbo_stream.remove(@face)
  end

  # POST /faces/:id/make_primary — use it as the person's picture
  def make_primary
    person = @face.person
    return head :unprocessable_entity unless person && @face.crop.attached?

    person.picture_from(@face)
    render turbo_stream: [
      turbo_stream.replace("person-picture", partial: "people/picture", locals: {person: person}),
      turbo_stream.replace("person-faces", partial: "people/faces", locals: {person: person, faces: person.saved_faces})
    ]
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
