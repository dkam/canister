class FaceGroupsController < ApplicationController
  include NamesFaces

  before_action :set_group

  # PATCH /face_groups/:id
  def update
    name_faces(@group.faces, record: @group, video: @group.video) { [] }
  end

  # DELETE /face_groups/:id — not someone worth naming
  def destroy
    @group.destroy!
    render turbo_stream: turbo_stream.replace("cast-check", partial: "videos/cast_checks/panel", locals: {video: @group.video})
  end

  # POST /face_groups/:id/ask_visage
  def ask_visage
    face = @group.faces.max_by { |f| f.score.to_f * f.width * f.height }
    ask_visage_about(face, form_url: face_group_path(@group), target: helpers.dom_id(@group, :visage))
  end

  private

  def set_group
    @group = FaceGroup.find(params[:id])
  end
end
