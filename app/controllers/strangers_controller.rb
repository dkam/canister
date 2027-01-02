# People who haven't been named yet, from every video. PeopleController lists them.
class StrangersController < ApplicationController
  include NamesFaces

  before_action :set_stranger, except: :combine

  # PATCH /strangers/:id
  def update
    nearby = strangers_near(@stranger)
    name_faces(@stranger.faces, record: @stranger) { answered(nearby) }
  end

  # DELETE /strangers/:id — not someone worth naming
  def destroy
    @stranger.destroy!
    render turbo_stream: answered([@stranger.id])
  end

  # POST /strangers/combine
  def combine
    strangers = Stranger.where(id: params[:stranger_ids]).to_a
    # They may have been answered on another page
    return render(turbo_stream: answered(Array(params[:stranger_ids]))) if strangers.empty?

    kept = Stranger.combine(strangers)
    render turbo_stream: [
      *answered(strangers.map(&:id) - [kept.id]),
      turbo_stream.replace(kept, partial: "strangers/stranger", locals: {stranger: kept, lookalikes: Faces::Lookalikes.call([kept])[kept.id]})
    ]
  end

  # POST /strangers/:id/ask_visage
  def ask_visage
    ask_visage_about(@stranger.faces.max_by(&:quality), form_url: stranger_path(@stranger), target: helpers.dom_id(@stranger, :visage))
  end

  private

  def set_stranger
    @stranger = Stranger.find(params[:id])
  end

  # Naming someone also answers for anyone in the same videos who looks just like them
  def strangers_near(stranger)
    FaceGroup.where(video_id: stranger.face_groups.select(:video_id)).distinct.pluck(:stranger_id)
  end

  # Takes those who are no longer waiting off the page, wherever they're suggested too
  def answered(ids)
    gone = ids - Stranger.where(id: ids).ids
    [
      *gone.flat_map { |id| [turbo_stream.remove("stranger_#{id}"), turbo_stream.remove_all(".lookalike-#{id}")] },
      turbo_stream.update("strangers-count", helpers.pluralize(Stranger.count, "person"))
    ]
  end
end
