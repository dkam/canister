require "test_helper"

class Faces::VisageClientTest < ActiveSupport::TestCase
  BASE = "https://visage.test"

  setup { @client = Faces::VisageClient.new("#{BASE}/") }

  test "uploads the face and returns the matches for the biggest one" do
    upload = stub_request(:post, "#{BASE}/gradio_api/upload")
      .with { |request| request.body.include?("face-bytes") }
      .to_return(body: '["/tmp/face.jpg"]')
    call = stub_request(:post, "#{BASE}/gradio_api/call/multiple_image_search")
      .with(body: {data: [{path: "/tmp/face.jpg", meta: {_type: "gradio.FileData"}}, 5]})
      .to_return(body: '{"event_id": "abc"}')
    answer([[
      {area: {w: 5, h: 5}, performers: [{name: "Edge Of Frame", confidence: 99}]},
      {area: {w: 80, h: 90}, performers: [
        {name: "Jane  Doe", confidence: 91, performer_url: "https://stashdb.org/performers/1"},
        {name: "", confidence: 80},
        {name: "Odd Link", confidence: 40, performer_url: "javascript:alert(1)"}
      ]}
    ]])

    matches = @client.search("face-bytes")

    assert_requested upload
    assert_requested call
    assert_equal [["Jane Doe", 91, "https://stashdb.org/performers/1"], ["Odd Link", 40, nil]], matches.map(&:to_a)
  end

  test "no face found means no matches" do
    stub_calls
    answer([{error: "No faces detected in the uploaded image."}])

    assert_empty @client.search("face-bytes")
  end

  test "a failed search is an error" do
    stub_calls
    stub_request(:get, "#{BASE}/gradio_api/call/multiple_image_search/abc").to_return(body: "event: error\ndata: null\n\n")

    assert_raises(Faces::VisageClient::Error) { @client.search("face-bytes") }
  end

  test "server trouble is reported in plain words" do
    stub_request(:post, "#{BASE}/gradio_api/upload").to_timeout
    assert_equal "Couldn't reach Visage at visage.test.", assert_raises(Faces::VisageClient::Error) { @client.search("x") }.message

    stub_request(:post, "#{BASE}/gradio_api/upload").to_return(status: 503)
    assert_match "503", assert_raises(Faces::VisageClient::Error) { @client.search("x") }.message

    stub_request(:post, "#{BASE}/gradio_api/upload").to_return(body: "<html>")
    assert_raises(Faces::VisageClient::Error) { @client.search("x") }
  end

  private

  def stub_calls
    stub_request(:post, "#{BASE}/gradio_api/upload").to_return(body: '["/tmp/face.jpg"]')
    stub_request(:post, "#{BASE}/gradio_api/call/multiple_image_search").to_return(body: '{"event_id": "abc"}')
  end

  def answer(data)
    stub_request(:get, "#{BASE}/gradio_api/call/multiple_image_search/abc")
      .to_return(body: "event: heartbeat\ndata: null\n\nevent: complete\ndata: #{data.to_json}\n\n")
  end
end
