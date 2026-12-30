require "test_helper"

class PlaybackProblemsControllerTest < ActionDispatch::IntegrationTest
  setup { @video = videos(:video) }

  test "reports a stream that stalled" do
    2.times do
      post video_playback_problem_path(@video), as: :json, headers: {"User-Agent" => "Safari"},
        params: {kind: "stalled", stream: "HLS", position: 61.24, attempt: 1, code: nil, src: "https://example.com/?secret"}
      assert_response :no_content
    end

    report = ErrorReport.sole
    assert_equal ["PlaybackProblem::Stalled", "HLS stalled", 2, @video.id],
      [report.error_class, report.message, report.occurrences, report.media_item_id]
    assert_equal({"playback" => {"position" => 61.2, "attempt" => 1.0, "browser" => "Safari"}}, report.context)
  end

  test "keeps each kind apart, and refuses any other" do
    %w[stalled failed gave_up].each { |kind| post video_playback_problem_path(@video), params: {kind: kind, stream: "HLS"}, as: :json }
    assert_equal 3, ErrorReport.count

    [nil, "other", ["stalled"], {a: 1}].each do |kind|
      post video_playback_problem_path(@video), params: {kind: kind}, as: :json
      assert_response :unprocessable_entity
    end
    assert_equal 3, ErrorReport.count
  end

  test "ignores numbers that aren't" do
    post video_playback_problem_path(@video), params: {kind: "failed", stream: "HLS", position: "1e999", code: [1], attempt: "x"}, as: :json
    assert_response :no_content
    assert_equal ["browser"], ErrorReport.sole.context["playback"].keys
  end

  test "the player knows where to send them" do
    get video_path(@video)
    assert_select "#video-player[data-player-problem-url-value=?]", video_playback_problem_path(@video)
  end
end
