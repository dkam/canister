require "test_helper"
require "support/show_test_helper"

class SearchesControllerTest < ActionDispatch::IntegrationTest
  include ShowTestHelper

  test "every page has the search box, which leads to All" do
    get tags_path

    assert_select "nav [data-controller=quick-search]" do
      assert_select "button[aria-label=Search]"
      assert_select "dialog form[action='#{media_path}'][method=get] input[name=q]"
    end
  end

  test "answers with links to what it finds" do
    show = create_show("Harbour", {1 => 1})
    episode = create_episode(create_show("Elsewhere", {}), 2, 5, title: "Harbour Storm")
    image = create_item(Image, "b.jpg", title: "Harbour at dusk")
    person = Person.create!(name: "Ann Harbour", note: "singer")
    tag = Tag.create!(name: "harbour")
    studio = Studio.new(name: "Harbour Studios").tap { |new| new.save!(validate: false) }

    get search_path(q: "harbour")

    assert_response :success
    assert_no_match "<html", response.body, "only the results"
    [show_path(show), video_path(episode), image_path(image), person_path(person), media_path(tags: [tag.id]), studio_path(studio), media_path(q: "harbour")]
      .each { |path| assert_select "a[role=option][href=?]", path, {count: 1}, path }
    assert_select "a", text: /Harbour Storm\s+Elsewhere · S2 E5/
    assert_select "a", text: /Ann Harbour \(singer\)/
  end

  test "says when there's nothing, and escapes what was typed" do
    get search_path(q: "<b>zzz")
    assert_select "p", text: "Nothing found for “<b>zzz”."

    get search_path
    assert_response :success
    assert_equal "", response.body.strip
  end
end
