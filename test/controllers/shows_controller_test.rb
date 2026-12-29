require "test_helper"
require "support/show_test_helper"

class ShowsControllerTest < ActionDispatch::IntegrationTest
  include ShowTestHelper

  setup do
    MediaItem.destroy_all
    @show = create_show("Lost", {1 => 2, 2 => 1}, date: "2004-09-22", rating: 80)
    @film = create_item(Video, "film.mp4", title: "Heat", created_at: 1.hour.ago)
  end

  test "the grids have one card for a show, and one for everything else" do
    get media_path
    assert_equal [@show, @film], shown
    assert_select "##{dom_id(@show)}", text: /Lost.*2004 · 2 seasons/m
    assert_select "##{dom_id(@show)} span", "3 episodes"

    get videos_path
    assert_select "#videos_grid > a", 2
    assert_select "#videos_grid ##{dom_id(@show)}"
    assert_select "#videos_grid [data-video-id]", 1
  end

  test "filters find shows, or the episodes that match by themselves" do
    other = create_show("Heat Wave", {1 => 1})
    pilot, second = episode(1, 1), episode(1, 2)
    pilot.update!(title: "The Heat Is On")
    second.add_tag("Beach")
    @show.add_tag("Island")
    [@show, @film].each { |item| item.add_tag("Good") }
    second.people << people(:person)
    pilot.update!(rating: 100)

    tag = ->(name) { [Tag.find_by!(name: name).id] }
    {
      {q: "heat"} => [@film, other, pilot],
      {q: "lost"} => [@show],
      {q: "Lost Good"} => [],
      {tags: tag["Beach"]} => [second],
      {tags: tag["Good"]} => [@film, @show],
      {tags: tag["Good"] + tag["Island"]} => [@show],
      {untagged: "1"} => [other],
      {rating: 80} => [@show],
      {rating: 100} => [pilot],
      {filter_people: [people(:person).id]} => [second],
      {media_type: "show"} => [other, @show],
      {media_type: "video"} => [@film],
      {media_type: "show", q: "heat"} => [other, pilot]
    }.each do |params, expected|
      get media_path(params)
      assert_response :success
      assert_equal expected.to_set, shown.to_set, params.inspect
      assert_equal expected.size, shown.size, params.inspect
      get videos_path(params.except(:media_type, :untagged))
      assert_response :success
    end
  end

  test "a show is sorted by its own title, date and rating" do
    @film.update!(date: "1995-12-15", rating: 100)
    {title: [@film, @show], date: [@film, @show], rating: [@show, @film], created_at: [@film, @show]}.each do |sort, expected|
      get media_path(sort: sort, direction: "asc")
      assert_equal expected, shown, sort
      get media_path(sort: sort, direction: "desc")
      assert_equal expected.reverse, shown, sort
    end
    %w[random size path duration].each do |sort|
      get media_path(sort: sort)
      assert_equal 2, shown.size
    end
  end

  test "a library shows the shows that it has episodes of" do
    mine, theirs = %w[Mine Theirs].map { |name| Library.create!(name: name, path: "/#{name}") }
    @show.episodes.first.update!(library: mine)
    get media_path(library_id: mine.id)
    assert_equal [@show], shown
    get media_path(library_id: theirs.id)
    assert_empty shown
  end

  test "the number of queries doesn't grow with the number of shows" do
    get media_path
    few = count_queries { get media_path }
    4.times { |i| create_show("Show #{i}", {1 => 2, 2 => 2}) }
    assert_operator count_queries { get media_path }, :<=, few
  end

  test "tags shows from the grid" do
    patch media_tags_path, params: {show_ids: [@show.id], ids: [@film.id], tag: "Good", operation: "add"}, as: :turbo_stream
    assert_includes response.body, "to 2 items"
    assert_equal [%w[Good], %w[Good], []], [@show, @film, @show.episodes.first].map(&:tag_list)
  end

  test "opens at the season they're up to" do
    get show_path(@show)
    assert_select "nav[aria-label=Seasons] a[aria-current]", "Season 1"
    assert_select "ol > li", 2
    assert_select "a", "Play S1 E1"

    User.sole.watch_of(episode(1, 2)).mark_finished
    get show_path(@show)
    assert_select "nav[aria-label=Seasons] a[aria-current]", "Season 2"
    assert_select "a[href=?]", video_path(episode(2, 1)), "Play S2 E1"

    get show_path(@show, season: 1)
    assert_select "ol > li", text: /Watched/, count: 1
  end

  test "marks a season as watched and back" do
    post show_season_watch_path(@show, 1)
    assert_redirected_to show_path(@show, season: "1")
    assert_equal 2, User.sole.watches.finished.count
    follow_redirect!
    assert_select "button", "Mark season 1 unwatched"
    assert_select "a", "Play S2 E1"

    delete show_season_watch_path(@show, 1)
    assert_empty Watch.all
    assert_raises(ActiveRecord::RecordNotFound) { post show_season_watch_path(@show, 9) }
  end

  test "offers a choice between versions of an episode" do
    create_episode(@show, 1, 1, height: 1080)
    get show_path(@show, season: 1)
    assert_select "ol > li", 2
    assert_select "ol > li:first-child a", text: "1080p"
  end

  test "an episode with no number or season still shows" do
    create_episode(@show, nil, nil, title: "Unaired")
    get show_path(@show, season: "other")
    assert_select "ol > li", text: /Unaired/
    get video_path(@show.episodes.find_by!(title: "Unaired"))
    assert_response :success
    post show_season_watch_path(@show, "other")
    assert_equal 1, User.sole.watches.finished.count
  end

  test "can be renamed, rated and tagged" do
    tag = Tag.create!(name: "Drama")
    patch show_path(@show), params: {show: {title: "LOST", rating: 60, tag_ids: [tag.id]}}, as: :json
    assert_equal ["LOST", 60, ["Drama"]], [@show.reload.title, @show.rating, @show.tag_list]
    patch show_path(@show), params: {show: {title: ""}}, as: :json
    assert_response :unprocessable_entity
  end

  test "an episode's page leads to its show and the next one" do
    get video_path(episode(1, 2))
    assert_select "nav[aria-label=Episode]" do
      assert_select "a[href=?]", show_path(@show, season: "1"), "Lost"
      assert_select "a[href=?]", video_path(episode(1, 1))
      assert_select "a[href=?]", video_path(episode(2, 1))
    end
    assert_select "#video-player[data-player-next-url-value=?]", video_path(episode(2, 1))
    assert_select "[data-player-target=upNext]", text: /Lost 2x1/

    get video_path(@film)
    assert_select "[data-player-target=upNext], nav[aria-label=Episode], [data-player-next-url-value]", 0
  end

  test "Continue watching offers the next episode, until the show is removed" do
    User.sole.watch_of(episode(1, 1)).mark_finished
    get root_path
    assert_select "section[aria-labelledby=continue-watching]", text: /Lost.*S1 E2 · Lost 1x2.*Next episode/m
    delete video_watch_path(episode(1, 2))
    get root_path
    assert_select "#continue-watching", 0
  end

  private

  def episode(season, number) = @show.episodes.find_by!(episode_number: number, seasons: {number: season})

  def shown
    css_select("#media input[name='ids[]'], #media input[name='show_ids[]']").map do |box|
      (box["name"] == "ids[]" ? MediaItem : Show).find(box["value"])
    end
  end

  def count_queries(&)
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:name] == "SCHEMA" }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &)
    count
  end
end
