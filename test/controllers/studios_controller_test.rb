require "test_helper"

class StudiosControllerTest < ActionDispatch::IntegrationTest
  setup do
    @studio = studios(:studio)
    @video = Video.create!(path: "film.mp4", title: "Film")
  end

  test "adds a studio from its name alone" do
    post studios_path, params: {name: " Ealing Studios "}, as: :json

    assert_response :created
    assert_equal({"id" => Studio.find_by!(name: "Ealing Studios").id, "name" => "Ealing Studios"}, response.parsed_body)
    get studios_path
    assert_select "a", text: /E\s+Ealing Studios\s+0 videos/
    get studio_path(Studio.find_by!(name: "Ealing Studios"))
    assert_response :success
  end

  test "gives back the studio that's already there, whatever its case" do
    assert_no_difference "Studio.count" do
      post studios_path, params: {name: "sTUDIO"}, as: :json
    end
    assert_equal @studio.id, response.parsed_body["id"]
  end

  test "refuses a studio with no name" do
    post studios_path, params: {name: " "}, as: :json
    assert_response :unprocessable_entity
  end

  test "searches by name" do
    Studio.create!(name: "Ealing")
    get search_studios_path(q: "eal", format: :json)
    assert_equal ["Ealing"], response.parsed_body.pluck("name")
  end

  test "a video's studio can be picked, changed and removed" do
    other = Studio.create!(name: "Ealing")
    get video_path(@video)
    assert_select "[data-controller=studio-select] option[selected]", 0
    assert_select "#studio-link a", 0

    [@studio, other].each do |studio|
      patch video_path(@video), params: {video: {studio_id: studio.id}}, as: :json
      assert_response :success
      get video_path(@video)
      assert_select "[data-controller=studio-select] option[selected]", studio.name
      assert_select "#studio-link a[href=?]", studio_path(studio), studio.name
    end

    patch video_path(@video), params: {video: {studio_id: nil}}, as: :json
    assert_nil @video.reload.studio
    assert_equal "Film", @video.title
  end

  test "a matched film's page has the studio too" do
    @video.update!(movie: Movie.create!(tmdb_id: 1, title: "Film"), studio: @studio)
    get video_path(@video)
    assert_select ".film-player"
    assert_select "#studio-link a", @studio.name
    assert_select "[data-controller=studio-select] option[selected]", @studio.name
  end
end
