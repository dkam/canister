require "test_helper"

class VideoCopiesControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @from, @to = %w[From To].map { |name| Library.create!(name: name, path: "/tmp/video-copies-#{name}", kind: "local") }
    @video = Video.create!(title: "Film", path: "film.mp4", library: @from)
  end

  test "offers the other libraries, and starts a copy" do
    get video_path(@video)
    assert_select "#copies summary", "Copy to…"
    assert_select "#copies button", "To"
    assert_select "#copies button", text: "From", count: 0

    assert_enqueued_jobs(1, only: CopyFileJob) { 2.times { post video_copies_path(@video), params: {library_id: @to.id} } }
    assert_response :success
    assert_match "Waiting to copy to To", response.body
    assert_no_match "Copy to…", response.body
    assert_equal "film.mp4", @video.file_copies.sole.path
  end

  test "says what went wrong, and can resume or cancel" do
    copy = FileCopy.start(@video, @to)
    copy.update!(status: "paused", problem: "no_space", size: 2.gigabytes, bytes_copied: 1.gigabyte)

    [video_path(@video), jobs_path].each do |page|
      get page
      assert_select "##{ActionView::RecordIdentifier.dom_id(copy)}", /paused.*1\.0 GB of 2\.0 GB \(50%\).*To doesn’t have enough free space/m
    end

    assert_enqueued_jobs(1, only: CopyFileJob) { patch video_copy_path(@video, copy) }
    assert_match "Waiting to copy to To", response.body

    delete video_copy_path(@video, copy)
    assert_match "Copy to…", response.body
    refute FileCopy.exists?(copy.id)
    delete video_copy_path(@video, copy)
    assert_response :success
  end

  test "can't go to a read-only library" do
    @to.update!(read_only: true)
    assert_raises(ActiveRecord::RecordNotFound) { post video_copies_path(@video), params: {library_id: @to.id} }
  end

  test "two videos can't be copied to the same place at once" do
    other = Library.create!(name: "Other", path: "/tmp/video-copies-other", kind: "local")
    FileCopy.start(Video.create!(title: "Another", path: "film.mp4", library: other), @to)
    post video_copies_path(@video), params: {library_id: @to.id}
    assert_match "already being copied there from another video", response.body
  end
end
