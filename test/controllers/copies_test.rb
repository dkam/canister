require "test_helper"

class CopiesTest < ActionDispatch::IntegrationTest
  setup do
    @one, @two = %w[One Two].map { |name| Library.create!(name: name, path: "/tmp/copies-#{name}", kind: "local") }
    @video = Video.create!(title: "Shared film", path: "film.mp4", library: @one)
    @video.media_files.create!(library: @two, path: "backup/film.mp4")
  end

  test "a video's page lists every copy" do
    get video_path(@video)
    assert_response :success
    assert_select "p", text: "2 copies:"
    [["film.mp4", @one], ["backup/film.mp4", @two]].each do |path, library|
      assert_select "p", text: "Path: #{path}"
      assert_select "details a[href=?]", library_path(library), text: library.name
    end
  end

  test "both libraries count it, and filtering by either shows it once" do
    [@one, @two].each do |library|
      get library_path(library)
      assert_select "a[href=?]", videos_path(library_id: library.id), text: /1\s*Browse video/
      get videos_path(library_id: library.id)
      assert_select "a[href=?]", video_path(@video)
      get "/media", params: {library_id: library.id}
      assert_response :success
    end
  end
end
