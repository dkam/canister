# Shared by single faces and groups of them: naming them, and asking Visage
module NamesFaces
  private

  # Yields for the streams that show the faces as named. The record is the face, group or
  # stranger whose form this came from.
  def name_faces(faces, record:)
    person = Faces::Namer.person_from(person_id: params[:person_id], new_name: params[:new_name], name: params[:name])
    return head :unprocessable_entity unless person

    # Keep where a new person was looked up
    person.update_column(:url, params[:url]) if person.url.blank? && params[:url].to_s.match?(%r{\Ahttps?://}i)
    Faces::Namer.call(faces, person: person)
    render turbo_stream: yield(person)
  rescue Faces::Namer::Ambiguous => e
    render turbo_stream: turbo_stream.update(helpers.dom_id(record, :which), partial: "faces/which_person",
      locals: {name: e.name, people: e.people, form_url: url_for(record), url: params[:url]})
  end

  # What a video's page shows about who's in it
  def people_streams(video)
    video.reload
    [
      turbo_stream.replace("people-picker", partial: "videos/people_picker", locals: {video: video}),
      turbo_stream.replace("person-cards", partial: "videos/person_cards", locals: {video: video}),
      turbo_stream.replace("cast-check", partial: "videos/cast_checks/panel", locals: {video: video})
    ]
  end

  def ask_visage_about(face, form_url:, target:)
    setting = Setting.current
    return head :forbidden unless setting.visage_enabled?

    matches = Faces::VisageClient.new(setting.visage_server).search(face.crop.download)
    render turbo_stream: turbo_stream.update(target, partial: "faces/visage_matches", locals: {matches: matches, form_url: form_url})
  rescue Faces::VisageClient::Error => e
    render turbo_stream: turbo_stream.update(target, partial: "faces/visage_error", locals: {message: e.message})
  end
end
