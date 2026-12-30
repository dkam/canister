require "test_helper"
require "support/show_test_helper"

class ParsedTitleTest < ActiveSupport::TestCase
  include ShowTestHelper

  setup { @library = Library.create!(name: "Movies", path: "/films", kind: "local") }

  test "a title that somebody typed wins, and clearing it brings the tidy name back" do
    video = create_item(Video, "2.Guns.2013.1080p.x264.mkv", library: @library)
    assert_equal ["2 Guns (2013)", nil], [video.display_title, video.title]

    video.update!(title: "Two Guns")
    assert_equal "Two Guns", video.display_title
    video.update!(title: "")
    assert_equal "2 Guns (2013)", video.display_title

    video.update!(path: "Heat (1995).mkv")
    assert_equal "Heat (1995)", video.display_title
  end

  test "searches find the tidy name and the file's own" do
    video = create_item(Video, "Total.Recall.2012.DC.1080p.x264-GRP.mkv", library: @library)
    ["total recall director", "recall 1080p grp"].each { |words| assert_equal [video], Video.full_search(words).to_a, words }
  end

  test "changing a library's types names its videos again" do
    video = create_item(Video, "Moby - Porcelain (Official Video)-13EifDb4GYs.mkv", library: @library)
    assert_equal File.basename(video.path, ".mkv"), video.display_title

    @library.update!(default_video_kind: "music_video")
    assert_equal "Moby - Porcelain", video.reload.display_title
  end

  test "clips and images keep the names they have" do
    clip = create_item(Video, "clips/Heat.1995.1080p.mp4", library: @library, made_from_marker: true)
    assert_equal "Heat.1995.1080p", clip.display_title
    assert_nil create_item(Image, "Heat.1995.1080p.png", library: @library).parsed_title
  end
end
