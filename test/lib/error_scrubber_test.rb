require "test_helper"

class ErrorScrubberTest < ActiveSupport::TestCaseWithoutFixtures
  test "hides passwords and S3 signatures, and leaves the rest readable" do
    {
      "GET https://dan:p%40ss@files.test:8443/a b.mp4 failed" => "GET https://[FILTERED]@files.test:8443/a b.mp4 failed",
      "s3.test/a.mp4?X-Amz-Date=1&X-Amz-Signature=abc: 403" => "s3.test/a.mp4?X-Amz-Date=1&X-Amz-Signature=[FILTERED] 403",
      "https://jelly.test/Videos/1/stream?static=true&ApiKey=abc: 403" => "https://jelly.test/Videos/1/stream?static=true&ApiKey=[FILTERED] 403",
      'Authorization: MediaBrowser Client="Canister", Token="abc"' => 'Authorization: MediaBrowser Client="Canister", Token="[FILTERED]"',
      "Authorization: Basic ZGFuOnBhc3N3b3Jk refused" => "Authorization: Basic [FILTERED] refused",
      "Basic authentication refused" => "Basic authentication refused",
      "https://files.test/dan@home.mp4" => "https://files.test/dan@home.mp4",
      "No frame at 3.0s" => "No frame at 3.0s"
    }.each { |text, scrubbed| assert_equal scrubbed, ErrorScrubber.scrub(text) }
  end

  test "hides secrets in a timing's addresses, and the values in its queries" do
    timing = Sentry::TransactionEvent.allocate
    timing.breadcrumbs = Object.new
    timing.contexts = {trace: {data: {"url" => "https://dan:secret@files.test/a.mp4"}}}
    timing.spans = [
      {op: "db.sql.active_record", description: "SELECT * FROM videos WHERE title LIKE '%it''s secret%' AND id = ?", data: {}},
      {op: "http.client", description: "GET https://dan:secret@files.test/a.mp4", data: {"url" => "https://s3.test/a?X-Amz-Signature=secret", "status" => 200}},
      {op: "file.service_url.active_storage", description: "Disk", data: {url: "/rails/active_storage/disk/secret/a.jpg"}}
    ]

    ErrorScrubber.transaction(timing)

    assert_nil timing.breadcrumbs
    assert_equal ["SELECT * FROM videos WHERE title LIKE ? AND id = ?", "GET https://[FILTERED]@files.test/a.mp4"],
      timing.spans.pluck(:description)
    assert_equal 200, timing.spans.last[:data]["status"]
    assert_no_match(/secret/, [timing.contexts, timing.spans].to_json)
  end
end
