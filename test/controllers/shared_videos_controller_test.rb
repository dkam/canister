require "test_helper"

# What somebody without a sign-in can do with a link
class SharedVideosControllerTest < ActionDispatch::IntegrationTest
  CONTENT = "0123456789".freeze

  setup do
    @dir = Dir.mktmpdir
    path = File.join(@dir, "Secret film name.mp4")
    File.binwrite(path, CONTENT)
    @video = videos(:video)
    @video.update_columns(path: path, video_codec: "h264", audio_codec: "aac", details: "Private notes")
    @share = share
    sign_out_browser
  end

  teardown { FileUtils.rm_rf(@dir) }

  test "the page has the video, a download and what a preview card needs, and nothing else" do
    host! "canister.test"
    https!
    get shared_video_path(@share.token)

    assert_response :success
    assert_nil response.headers["Set-Cookie"]
    assert_equal "no-store", response.headers["Cache-Control"]
    base = "https://canister.test/s/#{@share.token}"
    {"og:title" => "Look & see", "og:type" => "video.other", "og:url" => base, "og:image" => "#{base}/picture.jpg",
     "og:video" => "#{base}/preview.mp4", "og:video:secure_url" => "#{base}/preview.mp4", "og:video:type" => "video/mp4"}.each do |property, content|
      assert_select "meta[property=?][content=?]", property, content
    end
    assert_select "video[src=?]", "/s/#{@share.token}/video.mp4"
    assert_select "a", count: 1, text: "Download"
    assert_no_match(/Secret film|Private notes|#{@video.id}|Video Title/, response.body)
  end

  test "plays in pieces and downloads whole, under the name it was shared with" do
    get shared_video_file_path(@share.token), headers: {"Range" => "bytes=2-5"}
    assert_response :partial_content
    assert_equal ["2345", "video/mp4"], [response.body, response.media_type]

    get shared_video_download_path(@share.token)
    assert_equal CONTENT, response.body
    assert_match(/\Aattachment; filename="Look %26 see.mp4"; filename\*=UTF-8''Look%20&%20see.mp4/, response.headers["Content-Disposition"])
  end

  test "a converted copy is used instead of the file" do
    @share.converted.attach(io: StringIO.new("converted"), filename: "video.mp4", content_type: "video/mp4")
    get shared_video_file_path(@share.token), headers: {"Range" => "bytes=3-"}
    assert_equal ["verted", "bytes 3-8/9"], [response.body, response.headers["Content-Range"]]
    get shared_video_download_path(@share.token)
    assert_equal "converted", response.body
  end

  test "sends the picture and the preview" do
    get shared_video_picture_path(@share.token)
    assert_equal ["a picture", "image/jpeg"], [response.body, response.media_type]
    get shared_video_preview_path(@share.token), headers: {"Range" => "bytes=0-1"}
    assert_equal ["a ", "video/mp4"], [response.body, response.media_type]
  end

  test "an expired, removed, unfinished or made-up link opens nothing" do
    expired = share(expires_at: 1.second.ago)
    waiting = share(state: "waiting")
    removed = share.tap(&:destroy!)

    [expired.token, waiting.token, removed.token, "nonsense"].each do |token|
      get shared_video_path(token)
      assert_response :not_found
      assert_select "h1", "This link has expired, or was removed."
      assert_select "meta[property]", count: 0
      [shared_video_file_path(token), shared_video_preview_path(token), shared_video_picture_path(token), shared_video_download_path(token)].each do |path|
        get path
        assert_response :not_found, path
        assert_empty response.body
      end
      post shared_video_play_path(token)
      assert_response :not_found
    end
  end

  test "a link stops working the moment it expires" do
    @share.update!(expires_at: 1.hour.from_now)
    get shared_video_file_path(@share.token)
    assert_response :success
    travel 61.minutes
    get shared_video_file_path(@share.token)
    assert_response :not_found
  end

  test "counts plays, but not visits or whoever is signed in" do
    get shared_video_path(@share.token)
    assert_equal 0, @share.reload.play_count

    post shared_video_play_path(@share.token)
    assert_response :no_content
    assert_equal 1, @share.reload.play_count
    assert_not_nil @share.last_played_at

    sign_in_browser
    post shared_video_play_path(@share.token)
    assert_equal 1, @share.reload.play_count
  end

  private

  def share(state: "ready", expires_at: 1.day.from_now)
    @video.shares.create!(title: "Look & see", expires_at: expires_at).tap do |share|
      share.picture.attach(io: StringIO.new("a picture"), filename: "picture.jpg", content_type: "image/jpeg")
      share.preview.attach(io: StringIO.new("a preview"), filename: "preview.mp4", content_type: "video/mp4")
      share.update!(state: state)
    end
  end
end
