require "test_helper"
require "support/face_test_helper"

class PeopleControllerTest < ActionDispatch::IntegrationTest
  include FaceTestHelper

  setup do
    @video = videos(:video)
    @annie = person_named("Annie")
    @annie.update!(note: "Norwegian singer", alias_names: "Anne Lilia Berge Strand")
  end

  test "the picker's search says who's who" do
    Contribution.set_kinds(%w[actor musician], person: @annie, video: @video)
    namesake = person_named("Annie")
    get search_people_path(format: :json), params: {q: "annie"}

    assert_equal [
      {"id" => @annie.id, "name" => "Annie", "note" => "Norwegian singer", "aliases" => ["Anne Lilia Berge Strand"], "videos" => 1},
      {"id" => namesake.id, "name" => "Annie", "note" => nil, "aliases" => [], "videos" => 0}
    ], response.parsed_body
  end

  test "a second person can have the same name" do
    assert_difference("Person.called('Annie').count") { post people_path, params: {name: "Annie"}, as: :json }
    assert_response :created
  end

  test "the People page finds someone by any name" do
    get people_path, params: {q: "strand"}

    assert_select "a[href=?]", person_path(@annie), text: /Annie\s+Norwegian singer/
    assert_select "a[href^='/people/0']", 1
  end

  test "favorites only finds favorites, and everyone is found without it" do
    robyn = person_named("Robyn")
    robyn.update!(favorite: true)

    get people_path
    box = css_select("input[name=favorites]").sole
    get people_path, params: {favorites: box["value"]}
    assert_select "a[href=?]", person_path(robyn)
    assert_select "a[href=?]", person_path(@annie), count: 0
  end

  test "names and the note are edited on their own page" do
    get edit_person_path(@annie)
    assert_select "textarea", text: "Anne Lilia Berge Strand"

    patch person_path(@annie), params: {person: {name: "Annie Strand", alias_names: "Annie\nAnne", note: ""}}
    assert_redirected_to person_path(@annie)
    get person_path(@annie)
    assert_select "h1", "Annie Strand"
    assert_select "dd", "Anne"

    patch person_path(@annie), params: {person: {name: " "}}
    assert_response :unprocessable_entity
    assert_equal "Annie Strand", @annie.reload.name
  end

  test "someone already here can be made a band, with members new and known" do
    band = person_named("Massive Attack")
    Contribution.set_kinds(%w[musician], person: band, video: @video)

    patch person_path(band), params: {person: {name: band.name, kind: "group", member_choices: ["", @annie.id, band.id, "new:Daddy  G", "new: "]}}
    assert_redirected_to person_path(band)
    assert_equal ["Annie", "Daddy G"], band.reload.members.map(&:name)
    assert_equal [[@video], ["musician"]], [band.videos.to_a, band.contributions.map(&:kind)]
    assert_empty @annie.videos

    get person_path(band)
    assert_select "a[href=?]", person_path(@annie)
    get person_path(@annie)
    assert_select "a[href=?]", person_path(band)

    get edit_person_path(band)
    assert_select "input[type=checkbox][name='person[kind]'][checked]"
    assert_select "select option[selected]", 2

    patch person_path(band), params: {person: {kind: "group", member_choices: [""]}}
    assert_empty band.reload.members
  end

  test "a band that can't be saved keeps its members and makes nobody" do
    @annie.update!(kind: :group, members: [people(:person)])

    assert_no_difference("Person.count") do
      patch person_path(@annie), params: {person: {name: " ", kind: "group", member_choices: ["new:Daddy G"]}}
    end
    assert_response :unprocessable_entity
    assert_select "option[selected][value='new:Daddy G']", "Daddy G"
    assert_equal [people(:person)], @annie.reload.members.to_a
  end

  test "a band that's really one person has no members" do
    @annie.update!(kind: :group, members: [people(:person)])

    assert_no_difference("Person.count") do
      patch person_path(@annie), params: {person: {kind: "person", member_choices: [people(:person).id, "new:Daddy G"]}}
    end
    assert_predicate @annie.reload, :kind_person?
    assert_empty @annie.members
  end

  test "merging goes to the person kept" do
    other = person_named("Annie S")
    post person_merge_path(@annie), params: {other_id: other.id}

    assert_redirected_to person_path(@annie)
    refute Person.exists?(other.id)

    post person_merge_path(@annie), params: {other_id: @annie.id}
    assert_redirected_to edit_person_path(@annie)
    assert Person.exists?(@annie.id)
  end

  test "someone with no name can be opened and named" do
    @annie.update_columns(name: nil)
    get person_path(@annie)
    assert_select "h1", "Unnamed"
    get edit_person_path(@annie)
    assert_response :success
  end

  test "says what someone did in a video" do
    @video.people << @annie
    patch video_contribution_path(@video, @annie), params: {kinds: %w[director musician]}, as: :turbo_stream
    assert_select "turbo-stream[target=person-cards] summary", text: "Director and Musician"

    patch video_contribution_path(@video, @annie), as: :turbo_stream
    assert_select "turbo-stream[target=person-cards] summary", text: "Add role"

    assert_raises(ActiveRecord::RecordNotFound) { patch video_contribution_path(@video, people(:person)), as: :turbo_stream }
  end
end
