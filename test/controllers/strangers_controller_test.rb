require "test_helper"
require "support/face_test_helper"

class StrangersControllerTest < ActionDispatch::IntegrationTest
  include FaceTestHelper

  setup do
    @video = videos(:video)
    @other = Video.create!(path: "other.mp4", title: "Other")
  end

  test "the People page lists them only when asked" do
    stranger = group_of(@video, 1).stranger

    get people_path
    assert_select "input[name=unnamed]:not([checked])"
    assert_select "#stranger_#{stranger.id}", 0

    get people_path, params: {unnamed: "true"}
    assert_select "#stranger_#{stranger.id} a[href='#{video_path(@video, anchor: "face_group_#{stranger.face_groups.sole.id}")}']"
    assert_select "#strangers-count", "1 person"
  end

  test "the list goes on after the last one shown, even if others have been answered since" do
    strangers = Array.new(PeopleController::STRANGERS_SHOWN + 2) { |i| group_of(@video, i, count: 1).stranger }.sort_by(&:id).reverse
    get people_path, params: {unnamed: "true"}
    more = css_select("[data-endless-target=more] a").first["href"]
    strangers.first(3).each(&:destroy!)

    get more
    assert_select "[data-endless-list] > *", 2
    assert_select "#stranger_#{strangers.last.id}"
    assert_select "[data-endless-target=more]", 0
  end

  test "suggests the same person in another video, and never joins them by itself" do
    mine, theirs, = group_of(@video, 1).stranger, group_of(@other, 1).stranger
    beside, someone = group_of(@video, 1).stranger, group_of(@other, 2).stranger

    get people_path, params: {unnamed: "true"}

    assert_select "#stranger_#{mine.id} .lookalike-#{theirs.id} button", text: "Same person"
    assert_select "#stranger_#{mine.id} .lookalike-#{beside.id}", 0
    assert_select ".lookalike-#{someone.id}", 0
    assert_equal 4, Stranger.count
  end

  test "combining across videos makes one person, who is then named in all of them" do
    groups = [group_of(@video, 1), group_of(@video, 2), group_of(@other, 3)]
    strangers = groups.map(&:stranger)

    post combine_strangers_path, params: {stranger_ids: strangers.map(&:id)}, as: :turbo_stream

    kept = Stranger.sole
    assert_equal [@video, @other].map(&:id).sort, kept.face_groups.pluck(:video_id).sort
    assert_select "turbo-stream[action=replace][target='stranger_#{kept.id}']"
    (strangers - [kept]).each do |gone|
      assert_select "turbo-stream[action=remove][target='stranger_#{gone.id}']"
      assert_select "turbo-stream[action=remove][targets='.lookalike-#{gone.id}']"
    end
    get video_path(@video)
    assert_select "#cast-check [data-question]", text: /Also in\s+Other/

    patch stranger_path(kept), params: {name: "Annie"}, as: :turbo_stream

    assert_select "turbo-stream[action=remove][target='stranger_#{kept.id}']"
    annie = Person.find_by!(name: "Annie")
    assert_equal [[annie], [annie]], [@video, @other].map { |video| video.reload.people.to_a }
    assert_equal [6, 0, 0], [annie.faces.count, Stranger.count, FaceGroup.count]
  end

  test "naming someone on a video's page names them in the others" do
    group = group_of(@video, 1)
    Stranger.combine([group.stranger, group_of(@other, 2).stranger])

    patch face_group_path(group), params: {name: "Annie"}, as: :turbo_stream

    assert_equal ["Annie"], @other.reload.people.map(&:name)
  end

  test "asks which person it is when several have the name" do
    2.times { person_named("Annie") }
    stranger = group_of(@video, 1).stranger

    patch stranger_path(stranger), params: {name: "Annie"}, as: :turbo_stream

    assert_select "turbo-stream[target='which_stranger_#{stranger.id}'] form[action$='#{stranger_path(stranger)}']", 3
  end

  test "skipping someone here skips them everywhere, and on a video's page only there" do
    group = group_of(@video, 1)
    stranger = Stranger.combine([group.stranger, group_of(@other, 1).stranger])

    delete face_group_path(group), as: :turbo_stream
    assert_equal [@other], stranger.reload.videos.to_a

    delete stranger_path(stranger), as: :turbo_stream
    assert_equal [0, 0], [Stranger.count, Face.count]
  end

  test "a deleted video takes its strangers along" do
    group_of(@other, 1)
    @other.destroy!
    assert_equal 0, Stranger.count
  end
end
