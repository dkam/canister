# Merges someone else into a person, who keeps their name and page
class People::MergesController < ApplicationController
  # POST /people/:person_id/merge
  def create
    person = Person.find(params[:person_id])
    other = Person.find_by(id: params[:other_id])
    return redirect_to edit_person_path(person), alert: "Choose someone else to merge." if other.nil? || other == person

    PersonMerger.call(from: other, into: person)
    redirect_to person, notice: "#{other.display_name} is now part of #{person.display_name}."
  end
end
