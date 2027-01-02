require "test_helper"
require "support/mcp_test_helper"

class Settings::ActivitiesControllerTest < ActionDispatch::IntegrationTest
  include McpTestHelper

  SAFARI = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.2 Safari/605.1.15"

  setup do
    @dir = Dir.mktmpdir
    File.binwrite(File.join(@dir, "heat.mp4"), "0123456789")
    @video = Video.create!(title: "Heat", path: File.join(@dir, "heat.mp4"), video_codec: "h264", audio_codec: "aac", duration: 600)
    @user = User.sole
  end

  teardown { FileUtils.rm_rf(@dir) }

  def lines = css_select("turbo-frame#activity li p").map { |line| line.text.squish }

  test "nothing going on" do
    get settings_activity_path
    assert_select "turbo-frame#activity", /Nobody is watching or downloading anything/
    assert_select "nav[aria-label=Settings] a[aria-current=page]", "Activity"
  end

  test "somebody watching on the website" do
    get stream_video_path(@video), headers: {"Range" => "bytes=0-3", "User-Agent" => SAFARI}
    assert_equal "0123", response.body
    head stream_video_path(@video)
    put video_watch_path(@video), params: {position: 75}

    get settings_activity_path
    assert_equal ["Dan · Safari on Mac", "Playing · at 1:15 of 10:00 · 0.0 KB sent"], lines
  end

  test "a download on the website, and one on a phone that was cut off" do
    get stream_video_path(@video, download: 1), headers: {"User-Agent" => SAFARI}
    device = @user.devices.new(name: "Phone", app: "Streamyfin")
    token = device.connect!
    guid = JellyfinApi::Guid.from_id(@video.id)
    get "/jellyfin/Items/#{guid}/Download", params: {api_key: token}, headers: {"Range" => "bytes=0-3"}
    phone = Transfer.find_by!(viewer: "device:#{device.id}")
    assert_equal [4, 10, "download"], [phone.position, phone.size, phone.kind]
    phone.update!(cut_off_at: Time.current)

    get settings_activity_path
    assert_equal ["Dan · Streamyfin on Phone", "Cut off at 40%", "Dan · Safari on Mac", "All 0.0 KB sent"], lines

    get "/jellyfin/Items/#{guid}/Download", params: {api_key: token}, headers: {"Range" => "bytes=4-"}
    assert_equal ["456789", :finished], [response.body, phone.reload.state]
  end

  test "a smaller copy has no size until it's made" do
    device = @user.devices.create!(name: "Phone", app: "Streamyfin")
    transfer = Transfer.start(video: @video, viewer: Transfer::Viewer.device(device), kind: :download, from: 0, via: :conversion)
    transfer.sent(2048, position: 2048)
    get settings_activity_path
    assert_equal "Downloading · 2.0 KB so far, converting to a smaller copy", lines.last
  end

  test "a visitor with a shared link has no name, and their address isn't kept" do
    share = Share.create!(video: @video, expires_at: 1.day.from_now)
    share.update!(state: :ready)
    sign_out_browser
    get shared_video_download_path(share.token), headers: {"User-Agent" => SAFARI}
    assert_no_match "127.0.0.1", Transfer.sole.attributes.to_s

    sign_in_browser
    get settings_activity_path
    assert_equal "Someone with a shared link · Safari on Mac", lines.first
  end

  test "a bucket's own address can't be measured" do
    bucket = Library.create!(name: "Bucket", path: "s3://movies", kind: "s3", endpoint: "https://s3.test", username: "key", password: "secret", direct_links: true)
    get stream_video_path(Video.create!(title: "Far", path: "a.mp4", library: bucket))
    assert_response :redirect
    get settings_activity_path
    assert_equal "Streaming · straight from the bucket, so not measured", lines.last
  end

  test "a video plays even if it can't be written down" do
    Transfer.define_singleton_method(:new) { |*| raise ActiveRecord::StatementTimeout, "database is locked" }
    get stream_video_path(@video)
    assert_equal "0123456789", response.body
    assert_equal 0, Transfer.count
  ensure
    Transfer.singleton_class.remove_method(:new)
  end

  test "Claude can see it, but not which session it is" do
    token = connect_claude["access_token"]
    get stream_video_path(@video), headers: {"User-Agent" => SAFARI}
    put video_watch_path(@video), params: {position: 75}

    found, = use_tool(token, "list_activity")
    now = found["now"].sole
    assert_equal ["stream", "sending", "Dan", "Safari on Mac", 75, 100], now.values_at("kind", "state", "user", "device", "playing_at_seconds", "percent_sent")
    assert_equal({"id" => @video.id, "title" => "Heat"}, now["video"])
    assert_no_match(/session:|viewer/, response.body)
    assert_equal 1, use_tool(token, "canister_status").first["streams_and_downloads"]
  end
end
