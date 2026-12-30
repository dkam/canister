require "test_helper"

# Making links and removing them, signed in
class SharesTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup { @video = videos(:video) }

  test "makes a link that lasts as long as was chosen" do
    get video_shares_path(@video)
    assert_select "input[name='share[title]'][value='Video Title']"
    assert_select "option[selected]", "7 days"

    freeze_time
    {"1" => 1.day.from_now, "30" => 30.days.from_now, "9999" => 7.days.from_now, "" => nil}.each do |lasts, expires_at|
      assert_enqueued_with(job: PrepareShareJob) { post video_shares_path(@video), params: {share: {title: " Look ", lasts: lasts}} }
      assert_redirected_to video_shares_path(@video)
      share = Share.order(:id).last
      assert_equal ["Look", expires_at], [share.title, share.expires_at]
    end
  end

  test "the title is the video's if none is given" do
    post video_shares_path(@video), params: {share: {title: " ", lasts: "7"}}
    assert_equal "Video Title", Share.sole.title
  end

  test "shows the link once it's ready" do
    share = @video.shares.create!
    get video_shares_path(@video)
    assert_select "[role=status]", /Getting it ready/
    assert_select "input[readonly]", count: 0

    share.ready!
    [video_shares_path(@video), settings_shares_path].each do |page|
      get page
      assert_select "input[readonly][value=?]", "http://www.example.com/s/#{share.token}"
    end
    get video_path(@video)
    assert_select "a[href=?]", video_shares_path(@video), text: "Share"
  end

  test "one that failed can be tried again" do
    share = @video.shares.create!
    share.failed!
    get video_shares_path(@video)
    assert_select "[role=alert] button", "Try again"
    assert_enqueued_with(job: PrepareShareJob, args: [share.id]) { patch settings_share_path(share) }
    assert_predicate share.reload, :waiting?
  end

  test "removing one deletes it and its files" do
    share = @video.shares.create!
    share.picture.attach(io: StringIO.new("a picture"), filename: "picture.jpg", content_type: "image/jpeg")
    perform_enqueued_jobs(only: ActiveStorage::PurgeJob) { delete settings_share_path(share) }
    assert_empty Share.all
    assert_empty ActiveStorage::Blob.all
  end

  test "sharing a marker makes a video of it first, and then shares that" do
    marker = video_markers(:marker)
    url = video_video_marker_share_path(marker.video, marker)
    post url
    assert_response :unprocessable_entity

    marker.update!(end_seconds: 8)
    get url
    assert_redirected_to marker_path(marker)
    assert_enqueued_with(job: PromoteMarkerJob) { post url }
    assert_redirected_to url
    get url
    assert_select "[role=status]", /Making this into a video/

    marker.update_columns(promotion: "failed")
    get url
    assert_select "button", "Try again"

    clip = Video.create!(title: "Chase", path: "chase.mp4", library: Library.clips, made_from_marker: true)
    marker.update_columns(promoted_video_id: clip.id, promotion: nil)
    get url
    assert_redirected_to video_shares_path(clip)
    get marker_path(marker)
    assert_select "a[href=?]", video_shares_path(clip), text: "Share"
  end

  test "a video that may not be downloaded from its server can't be shared" do
    server = JellyfinServer.create!(name: "Sam's", url: "https://jelly.test", jellyfin_id: "a" * 32, user_id: "b" * 32, username: "dan", access_token: "token")
    library = Library.create!(name: "Sam's films", kind: "jellyfin", path: "c" * 32, jellyfin_server: server)
    @video.update!(library: library)
    server.update_columns(allows_downloads: false)

    get video_shares_path(@video)
    assert_select "form[action=?]", video_shares_path(@video), count: 0
    assert_no_difference("Share.count") { post video_shares_path(@video), params: {share: {lasts: "7"}} }
    assert_response :unprocessable_entity
  end

  test "an address never reaches an error report or Claude" do
    share = @video.shares.create!
    text = "GET https://canister.test/s/#{share.token}/video.mp4 failed"
    assert_equal "GET https://canister.test/s/[FILTERED]/video.mp4 failed", ErrorScrubber.scrub(text)
    assert_equal "token [FILTERED]", SafeText.new.clean("token #{share.token}")
  end
end
