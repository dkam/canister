require "test_helper"
require "support/show_test_helper"

class VideoKindsControllerTest < ActionDispatch::IntegrationTest
  include ShowTestHelper

  setup do
    MediaItem.destroy_all
    @movies = Library.create!(name: "Movies", path: "/films", kind: "local")
    @bucket = Library.create!(name: "Sleeper", path: "s3://media", kind: "s3")
    @film, @extra = %w[Heat/Heat.mkv Heat/Extras/Making.mkv].map { |path| create_item(Video, path, library: @movies) }
    @song = create_item(Video, "Video/MusicVideos/Vogue.mkv", library: @bucket)
    @show = create_show("Lost", {1 => 2})
  end

  test "Movies, TV and Music Videos each show one kind, from every library" do
    {movies_path => [@film], tv_path => [@show], music_videos_path => [@song]}.each do |path, expected|
      get path
      assert_response :success
      assert_equal expected, shown, path
      assert_select "nav a[aria-current=page][href=?]", path
      assert_select "form[action=?] input[name=video_kind]", path, count: 0
      assert_select "a", text: "Clear all filters", count: 0
    end

    second = create_item(Video, "Movies/Alien.mkv", library: @bucket)
    get movies_path
    assert_equal [@film, second].to_set, shown.to_set
    get movies_path(library_id: @bucket.id)
    assert_equal [second], shown
    assert_select "a[href=?]", movies_path, text: "Clear all filters"
    get movies_path(q: "heat", video_kind: "extra")
    assert_equal [@film], shown
    get music_videos_path(q: "nothing")
    assert_select "p", "No music videos found."
  end

  test "Videos has everything, and can be narrowed to a type" do
    get videos_path
    assert_equal 4, shown.size
    get videos_path(video_kind: "extra")
    assert_equal [@extra], shown
    get videos_path(video_kind: "nonsense")
    assert_empty shown
  end

  test "the count and the message about finding nothing change with the filters" do
    get videos_path
    assert_select "turbo-frame#videos p", /4 items/

    # What the browser asks for when a filter changes, which replaces only the frame
    get videos_path(q: "nothing"), headers: {"Turbo-Frame" => "videos"}
    assert_select "turbo-frame#videos" do
      assert_select "p", "No items found"
      assert_select "p", "No videos found."
      assert_select "a[data-turbo-frame=_top][href=?]", videos_path, text: "Clear filters"
    end
  end

  test "clips are on their own page, beside the markers, and not among the videos" do
    get clips_path
    assert_select "turbo-frame#videos p", "No clips yet."
    assert_select "turbo-frame#videos a[data-turbo-frame=_top][href=?]", markers_path

    clip = create_item(Video, "chase.mp4", library: Library.clips, made_from_marker: true)
    meme = create_item(Video, "Memes/cat.mp4", library: @bucket)
    get videos_path
    assert_includes shown, meme
    refute_includes shown, clip
    meme.choose_kind("clip")

    get clips_path
    assert_equal [clip, meme].to_set, shown.to_set
    assert_select "nav[aria-label='Markers and clips'] a[aria-current=page]", "Clips"
    assert_select "#nav-links a[aria-current=true]", "Markers"
    get videos_path
    assert_equal 4, shown.size
    assert_select "input[name=video_kind][value=clip]", count: 0
    get videos_path(q: "chase")
    assert_empty shown
    get clips_path(q: "nothing")
    assert_select "p", "No clips found."
    assert_select "p", text: "No clips yet.", count: 0
    get media_path
    assert_select "[id$='#{clip.id}']"
  end

  test "a library's clips and a tag's are counted apart from its videos" do
    clip = create_item(Video, "chase.mp4", library: @bucket, made_from_marker: true)
    [clip, @song].each { |video| video.add_tag("Loud") }
    tag = Tag.find_by!(name: "Loud")

    get library_path(@bucket)
    assert_select "a[href=?]", videos_path(library_id: @bucket.id), /\A\s*1\s*Browse video/
    assert_select "a[href=?]", clips_path(library_id: @bucket.id), /\A\s*1\s*Browse clip/
    get videos_path(library_id: @bucket.id, q: "chase")
    assert_select "turbo-frame#videos a[href=?]", clips_path(library_id: @bucket.id)

    get tags_path
    assert_select "a[href=?]", videos_path(tags: [tag.id]), "1 video"
    assert_select "a[href=?]", clips_path(tags: [tag.id]), "1 clip"
  end

  test "a folder of clips" do
    meme = create_item(Video, "Memes/cat.mp4", library: @bucket)
    @bucket.update!(folder_kinds: {"Memes" => "clip"})
    assert meme.reload.kind_clip?
    moment = create_item(Video, "Memes/Lost S01E02.mp4", library: @bucket)
    EpisodeFiler.new(@bucket).file(moment, moment.path)
    assert_nil moment.reload.season_id
  end

  test "a film's page lists its extras, and theirs lead back to it" do
    get video_path(@film)
    assert_select "#extras ##{dom_id(@extra)}"
    get video_path(@extra)
    assert_select "a[href=?]", video_path(@film), "Heat"
    assert_select "#extras", count: 0
  end

  test "corrects a video's type from its page" do
    get video_path(@extra)
    assert_select "form[action=?] option:first-child", video_kind_path(@extra), "Automatic (Extra)"
    patch video_kind_path(@extra), params: {kind: "movie"}
    assert_redirected_to video_path(@extra)
    follow_redirect!
    assert_select "#video_kind option[selected]", "Movie"
    assert @extra.reload.kind_movie?

    patch video_kind_path(@extra), params: {kind: "nonsense"}
    assert_response :unprocessable_entity
    patch video_kind_path(@extra), params: {kind: ""}
    assert @extra.reload.kind_extra?
  end

  test "a library's form sets its type and its folders'" do
    gig = create_item(Video, "Gigs/Live.mkv", library: @bucket)
    get edit_library_path(@bucket)
    assert_select "#library_default_video_kind option", 6
    assert_select "#library-folders option[value='Video/MusicVideos']"

    save = ->(*rows) { patch library_path(@bucket), params: {library: {default_video_kind: "movie", folder_kinds: [{path: ""}, *rows]}} }
    save.call({path: "Gigs", kind: "music_video"}, {path: "Home", kind: "other"})
    assert_equal({"Gigs" => "music_video", "Home" => "other"}, @bucket.reload.folder_kinds)
    assert gig.reload.kind_music_video?
    follow_redirect!
    assert_select "dt:contains('Folders that differ') + dd", /Gigs: Music video/
    assert_select "a[href=?]", videos_path(video_kind: "music_video", library_id: @bucket.id), "Music video (2)"
    get edit_library_path(@bucket)
    assert_select "[data-folder-kinds-target=rows] input[value=Gigs]"

    save.call
    assert_equal({}, @bucket.reload.folder_kinds)
    assert gig.reload.kind_movie?
  end

  def shown
    css_select("#videos_grid > a").map { |card| MediaItem.find_by(id: card["id"][/_(\w+)\z/, 1]) || Show.find(card["id"][/_(\w+)\z/, 1]) }
  end
end
