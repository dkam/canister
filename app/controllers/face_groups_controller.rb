class FaceGroupsController < ApplicationController
  include NamesFaces

  before_action :set_group

  # PATCH /face_groups/:id — wherever else they are, too
  def update
    name_faces(@group.stranger.faces, record: @group) { people_streams(@group.video) }
  end

  # DELETE /face_groups/:id — not someone worth naming in this video
  def destroy
    @group.destroy!
    render turbo_stream: turbo_stream.replace("cast-check", partial: "videos/cast_checks/panel", locals: {video: @group.video})
  end

  # POST /face_groups/:id/ask_visage
  def ask_visage
    face = @group.faces.max_by(&:quality)
    ask_visage_about(face, form_url: face_group_path(@group), target: helpers.dom_id(@group, :visage))
  end

  private

  def set_group
    @group = FaceGroup.find(params[:id])
  end
end
