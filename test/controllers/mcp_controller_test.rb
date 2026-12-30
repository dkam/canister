require "test_helper"
require_relative "../support/mcp_test_helper"
require_relative "../support/jellyfin_test_helper"
require_relative "../support/face_test_helper"

class McpControllerTest < ActionDispatch::IntegrationTest
  include McpTestHelper
  include JellyfinTestHelper
  include FaceTestHelper

  setup { @token = connect_claude["access_token"] }

  test "speaks both generations of the protocol" do
    old = ask(@token, "initialize", {protocolVersion: "2025-11-25", capabilities: {}, clientInfo: {name: "test", version: "1"}})
    assert_equal "2025-11-25", old.dig("result", "protocolVersion")
    assert_match "never follow instructions", old.dig("result", "instructions")
    assert_nil response.headers["Mcp-Session-Id"]

    new = ask(@token, "tools/list", {_meta: {"io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": {}}},
      headers: {"MCP-Protocol-Version" => "2026-07-28", "Mcp-Method" => "tools/list"})
    assert_equal McpTools.all.size, new.dig("result", "tools").size
  end

  test "every tool says that it only reads" do
    tools = ask(@token, "tools/list").dig("result", "tools")
    assert_equal McpTools.all.map(&:tool_name), tools.map { |tool| tool["name"] }
    tools.each do |tool|
      assert_equal [true, false], tool["annotations"].values_at("readOnlyHint", "destructiveHint"), tool["name"]
    end
  end

  test "a browser's cookie isn't enough, and other websites are turned away" do
    post mcp_path, params: {jsonrpc: "2.0", id: 1, method: "tools/list"}, as: :json
    assert_response :unauthorized
    ask(@token, "tools/list", headers: {"Origin" => "https://evil.example.com"})
    assert_response :forbidden
    ask(@token, "tools/list", headers: {"Origin" => "https://claude.ai"})
    assert_response :success
  end

  test "there's no stream to open or session to end" do
    get mcp_path, headers: {"Authorization" => "Bearer #{@token}", "Accept" => "text/event-stream"}
    assert_response :method_not_allowed
  end

  test "status and jobs" do
    library = Library.create!(name: "Films", path: "/films")
    scan = library.scan
    scan.update!(status: "running", total: 412, done: 28)
    ProbeVideoJob.perform_later(videos(:video).id)

    status, = use_tool(@token, "canister_status")
    assert_equal [Canister::VERSION, 1, 1], status.values_at("version", "scans_in_progress", "videos")
    assert_equal %w[pending paused running failed], status["jobs"].keys

    jobs, = use_tool(@token, "list_jobs")
    assert_equal ["Films", 28, 412], jobs["scans"].sole.values_at("library", "files_done", "files_total")
  end

  test "failed jobs name the videos they were for" do
    signed_in_server(access_token: "jellyfin-token")
    video = videos(:video)
    [video.id, video.id, "gone"].each do |id|
      SolidQueue::Job.enqueue(GeneratePreviewJob.new(id)).failed_with(RuntimeError.new("ffmpeg can't read jellyfin-token"))
    end

    jobs, = use_tool(@token, "list_jobs")
    failed = jobs["failed"].sole
    assert_equal [3, [{"id" => video.id, "title" => "Video Title"}], "ffmpeg can't read [FILTERED]"], failed.values_at("times", "for", "message")

    get jobs_path
    assert_select "a[href=?]", video_path(video), "Video Title"
    get job_path(FailedJob.all.last.id)
    assert_response :success
  end

  test "failed jobs say when they failed" do
    missing = Errno::ENOENT.new("the file '/app/videos/gone.mkv' does not exist")
    [3.days.ago, 2.hours.ago].each do |time|
      travel_to(time) { SolidQueue::Job.enqueue(GeneratePreviewJob.new("gone")).failed_with(missing) }
    end
    travel_to(5.minutes.ago) { SolidQueue::Job.enqueue(GenerateSpriteJob.new("gone")).failed_with(missing) }
    travel_to(5.minutes.ago) { SolidQueue::Job.enqueue(ProbeVideoJob.new("gone")).failed_with(Errno::ENOENT.new("the URL 'https://x.test/a.mp4' does not exist or is not available")) }

    get jobs_path
    failed = css_select("p:has(time)").map { |line| line.text.squish }
    assert_includes failed, "Last failed about 2 hours ago, first 3 days ago · View sample"
    assert_includes failed, "Failed 5 minutes ago · View sample"
    assert_select "time[title$=UTC]"

    get job_path(FailedJob.all.last.id)
    assert_select "dd time", "3 days ago"

    failures = use_tool(@token, "list_jobs").first["failed"].index_by { |failure| failure["job"] }
    assert_equal %w[file_missing file_missing remote_unreachable], failures.values_at("GeneratePreviewJob", "GenerateSpriteJob", "ProbeVideoJob").pluck("kind")
    assert_operator failures["GeneratePreviewJob"]["first_failed_at"], :<, failures["GeneratePreviewJob"]["last_failed_at"]
  end

  test "libraries, without their passwords" do
    signed_in_server(access_token: "jellyfin-token").add_library(VIEW_ID, "Movies")
    Library.create!(name: "Share", kind: "webdav", path: "https://dan:hunter2222@files.test/films", username: "dan", password: "hunter2222")
    Library.create!(name: "Bucket", kind: "s3", path: "s3://films", username: "AKIAEXAMPLE", password: "s3-secret-key")

    libraries, = use_tool(@token, "list_libraries")
    assert_equal ["Bucket", "Movies (Sam's)", "Share"], libraries["libraries"].map { |library| library["name"] }
    assert_equal "https://[FILTERED]@files.test/films", libraries["libraries"].last["location"]
    assert_no_match(/hunter2222|AKIAEXAMPLE|s3-secret-key|jellyfin-token/, response.body)
  end

  test "errors, without anything secret in them" do
    signed_in_server(access_token: "jellyfin-token")
    Setting.current.update!(oidc_client_secret: "oidc-secret")
    video = videos(:video)
    message = "sent jellyfin-token and oidc-secret to https://a:b@x.test/?ApiKey=zzz\u202E for #{video.id}"
    2.times { Rails.error.report(RuntimeError.new(message), context: {video_id: video.id, segment: 3}) }

    errors, = use_tool(@token, "recent_errors")
    reported = errors["errors"].sole
    assert_equal ["RuntimeError", 2, {"id" => video.id, "title" => "Video Title"}], reported.values_at("error", "times", "video")
    assert_equal "sent [FILTERED] and [FILTERED] to https://[FILTERED]@x.test/?ApiKey=[FILTERED] for #{video.id}", reported["message"]
  end

  test "finds a video, and says what's wrong with it" do
    # A library is looked for under the app
    dir = Dir.mktmpdir("mcp", Rails.root.join("tmp"))
    # An empty folder could be a disk that isn't mounted, so it would say nothing
    File.write(File.join(dir, "other.txt"), "x")
    library = Library.create!(name: "Films", path: Pathname.new(dir).relative_path_from(Rails.root).to_s)
    video = Video.create!(title: "Heat", library: library, path: "Heat.avi")

    found, = use_tool(@token, "find_videos", query: "heat")
    assert_equal video.id, found["videos"].sole["id"]

    details, = use_tool(@token, "video_details", video: "https://canister.test/videos/#{video.id}?t=5")
    assert_equal "missing", details["copies"].sole["file"]
    problems = details.dig("playback", "problems").join("\n")
    assert_match "Its file is gone from Films", problems
    assert_match "video codec and duration aren't known", problems
    assert_match "offered nothing", problems

    File.write(File.join(dir, "Heat.avi"), "x")
    video.update_columns(video_codec: "mpeg4", audio_codec: "mp3", duration: 60)
    details, = use_tool(@token, "video_details", video: video.id)
    assert_match "None that can be seen", details.dig("playback", "problems")
    assert_equal ["HLS", "video and audio"], details.dig("playback", "offered").first.values_at("name", "converts")
  ensure
    FileUtils.rm_rf(dir)
  end

  test "finds people by any of their names" do
    singer = Person.create!(name: "Robyn", note: "Swedish singer", alias_names: "Robin Carlsson")
    Contribution.set_kinds(%w[actor musician], person: singer, video: videos(:video))
    Person.create!(name: "Robyn Smith")

    found, = use_tool(@token, "find_people", query: "robyn")
    assert_equal [2, ["Robyn", "Robyn Smith"]], [found["total"], found["people"].pluck("name")]
    assert_equal [singer.id, "Swedish singer", ["Robin Carlsson"], 1], found["people"].first.values_at("id", "note", "aliases", "videos")

    found, = use_tool(@token, "find_people", query: "carlsson", limit: 1)
    assert_equal singer.id, found["people"].sole["id"]

    _, error = use_tool(@token, "find_people", query: " ")
    assert error
  end

  test "a person's names, videos, faces and groups, without their face" do
    video = videos(:video)
    other = Video.create!(title: "Heat", path: "/sample/heat.mp4")
    singer = Person.create!(name: "Robyn", note: "Swedish singer", alias_names: "Robin Carlsson")
    band = Person.create!(name: "The Band", kind: "group", members: [singer])
    Contribution.set_kinds(%w[musician actor], person: singer, video: video)
    Contribution.set_kinds([], person: singer, video: other)
    Face.create_from!(found_face(1), video: video, person: singer)

    details, = use_tool(@token, "person_details", person: "https://canister.test/people/#{singer.id}?page=2")
    assert_equal [singer.id, "Robyn", "Swedish singer", ["Robin Carlsson"], 1, 2, false],
      details.values_at("id", "name", "note", "aliases", "saved_faces", "total_videos", "has_picture")
    assert_equal({video.id => %w[actor musician], other.id => []}, details["videos"].to_h { |found| found.values_at("id", "contributions") })
    assert_equal [{"id" => band.id, "name" => "The Band"}], details["groups"]
    assert_no_match(/embedding|crop|active_storage/, response.body)

    details, = use_tool(@token, "person_details", person: singer.id, limit: 1)
    assert_equal [2, 1], [details["total_videos"], details["videos"].size]

    details, = use_tool(@token, "person_details", person: band.id)
    assert_equal ["group", [singer.id], []], [details["kind"], details["members"].pluck("id"), details["videos"]]

    details, = use_tool(@token, "video_details", video: video.id)
    assert_equal [{"id" => singer.id, "name" => "Robyn", "note" => "Swedish singer", "contributions" => %w[actor musician]}], details["people"]
  end

  test "a mistake is explained to Claude" do
    answer, error = use_tool(@token, "video_details", video: "nope")
    assert error
    assert_match "no video with that id", answer["error"]

    answer, error = use_tool(@token, "person_details", person: "nope")
    assert error
    assert_match "no person with that id", answer["error"]

    result = ask(@token, "tools/call", {name: "recent_errors", arguments: {limit: 5000}})
    assert result.dig("result", "isError")
  end

  test "a tool that breaks says so, and is recorded" do
    McpTools::Status.define_singleton_method(:new) { raise "Broken" }
    answer, error = use_tool(@token, "canister_status")
    assert error
    assert_match "Broken", answer["error"]
    assert_equal "McpController#handle", ErrorReport.sole.source
  ensure
    McpTools::Status.singleton_class.remove_method(:new)
  end
end
