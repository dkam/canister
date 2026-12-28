require "test_helper"

class Library::S3BackendTest < ActiveSupport::TestCaseWithoutFixtures
  ENDPOINT = "http://s3.test:9000"

  setup do
    @library = Library.new(name: "Bucket", path: "s3://media/tv", kind: "s3", endpoint: ENDPOINT,
      username: "key", password: "secret")
    @backend = @library.backend
  end

  test "list_files follows pages and returns paths relative to the prefix" do
    stub_list(["tv/", "tv/a.mp4", "tv/._a.mp4", "tv/.trash/b.mp4", "tv/notes.txt"], next_token: "more")
    stub_list(["tv/Season 1/C+C & É.MKV"], token: "more")

    assert_equal ["a.mp4", "Season 1/C+C & É.MKV"], @backend.list_files(extensions: %w[mp4 mkv])
  end

  test "list_files returns nothing when the bucket refuses" do
    stub_request(:get, /s3\.test/).to_return(status: 403)

    assert_equal [], @backend.list_files(extensions: %w[mp4])
  end

  test "a library without a folder uses the whole bucket" do
    stub_request(:get, "#{ENDPOINT}/media").with(query: hash_including("prefix" => ""))
      .to_return(body: list_xml(["a.mp4"]), headers: xml)

    ["s3://media/", "s3://media"].each do |path|
      @library.path = path
      assert_equal ["a.mp4"], @backend.list_files(extensions: %w[mp4]), path
      assert_equal "/media/a.mp4", URI(@backend.direct_url("a.mp4")).path, path
    end
  end

  test "file_status is present when the object is there" do
    stub_head(200)
    assert_equal :present, @backend.file_status("a.mp4")
  end

  test "file_status is missing when the object is gone from a readable bucket" do
    stub_head(404)
    stub_get_error("NoSuchKey")
    stub_list(["tv/b.mp4"])
    assert_equal :missing, @backend.file_status("a.mp4")
  end

  test "file_status is unknown when a 404 isn't about the object" do
    stub_head(404)
    stub_list(["tv/b.mp4"])

    ["NoSuchBucket", "NotFound", nil].each do |code|
      stub_get_error(code)
      assert_equal :unknown, @backend.file_status("a.mp4"), code.inspect
    end
  end

  test "file_status is unknown when the whole folder is empty" do
    stub_head(404)
    stub_get_error("NoSuchKey")
    stub_list([])
    assert_equal :unknown, @backend.file_status("a.mp4")
  end

  test "file_status is unknown when access is denied or the service is down" do
    stub_head(403)
    assert_equal :unknown, @backend.file_status("a.mp4")

    WebMock.reset!
    stub_request(:head, /s3\.test/).to_timeout
    assert_equal :unknown, @backend.file_status("a.mp4")
  end

  test "populated? needs something in the prefix besides its folder object" do
    stub_list(["tv/"])
    refute @backend.populated?

    WebMock.reset!
    stub_list(["tv/", "tv/a.mp4"])
    assert @backend.populated?
  end

  test "probe asks the bucket once and treats a refusal as reachable, but not an error behind it" do
    {200 => true, 403 => true, 404 => true, 421 => false, 501 => false}.each do |status, reachable|
      WebMock.reset!
      stub_request(:head, "#{ENDPOINT}/media").to_return(status: status)
      assert_equal reachable, @backend.probe, status
      assert_not_requested :get, /s3\.test/
    end

    WebMock.reset!
    stub_request(:head, /s3\.test/).to_timeout
    refute @backend.probe
  end

  test "read_range asks for an inclusive byte range" do
    stub_request(:get, "#{ENDPOINT}/media/tv/a.mp4").with(headers: {"Range" => "bytes=0-3"})
      .to_return(status: 206, body: "abcd")

    assert_equal "abcd", @backend.read_range("a.mp4", 0..3)
  end

  test "direct_url is signed, lasts for hours and sets a playable content type" do
    uri = URI(@backend.direct_url("Season 1/a.mp4"))
    query = URI.decode_www_form(uri.query).to_h

    assert_equal "/media/tv/Season%201/a.mp4", uri.path
    assert_equal "video/mp4", query["response-content-type"]
    assert_equal 12.hours.to_i.to_s, query["X-Amz-Expires"]
    assert query["X-Amz-Signature"].present?
    assert_not_requested :any, /s3\.test/
  end

  test "direct_url gives images their own content type" do
    query = URI.decode_www_form(URI(@backend.direct_url("cat.GIF")).query).to_h
    assert_equal "image/gif", query["response-content-type"]
  end

  test "direct_url is nil for a loopback endpoint, which FFmpeg can still use" do
    %w[http://127.0.0.1:8083 http://127.0.1.1:8083 http://localhost:8083 http://[::1]:8083].each do |endpoint|
      @library.endpoint = endpoint
      backend = Library::S3Backend.new(@library)

      assert_nil backend.direct_url("a.mp4"), endpoint
      assert backend.ffmpeg_input("a.mp4").start_with?("#{endpoint}/media/tv/a.mp4?"), endpoint
    end
  end

  test "direct_url is given for endpoints on other machines" do
    %w[http://192.168.1.10:9000 https://localhost.example.com http://silo:8082].each do |endpoint|
      @library.endpoint = endpoint
      assert Library::S3Backend.new(@library).direct_url("a.mp4").start_with?(endpoint), endpoint
    end
  end

  test "stream_range asks the service for exactly the range" do
    stub_request(:get, "#{ENDPOINT}/media/tv/a.mp4").with(headers: {"Range" => "bytes=2-5"})
      .to_return(status: 206, body: "2345", headers: {"Content-Length" => "4"})

    received = +""
    @backend.stream_range("a.mp4", 2..5) { |chunk| received << chunk }

    assert_equal "2345", received
  end

  test "stream_range refuses a service that ignores the range" do
    stub_request(:get, "#{ENDPOINT}/media/tv/a.mp4")
      .to_return(status: 200, body: "0123456789", headers: {"Content-Length" => "10"})

    assert_raises(RuntimeError) { @backend.stream_range("a.mp4", 2..5) { flunk } }
  end

  test "stream_range doesn't pass off an error's body as video" do
    stub_get_error("NoSuchKey")

    assert_raises(Aws::S3::Errors::NoSuchKey) { @backend.stream_range("a.mp4", 2..5) { flunk } }
  end

  test "ffmpeg_input is safe inside double quotes in a shell command" do
    refute_match(/["$`\\!]/, @backend.ffmpeg_input("\"$HOME\" `id` \\ !.mp4"))
  end

  test "without an endpoint it uses the bucket's AWS host" do
    @library.endpoint = ""
    @library.region = "ap-southeast-2"

    assert_equal "media.s3.ap-southeast-2.amazonaws.com", URI(@backend.direct_url("a.mp4")).host
  end

  private

  def stub_head(status)
    stub_request(:head, "#{ENDPOINT}/media/tv/a.mp4").to_return(status: status)
  end

  def stub_get_error(code)
    stub_request(:get, "#{ENDPOINT}/media/tv/a.mp4")
      .to_return(status: 404, body: code ? "<Error><Code>#{code}</Code></Error>" : "", headers: xml)
  end

  def stub_list(keys, token: nil, next_token: nil)
    query = {"list-type" => "2", "prefix" => "tv/"}
    query["continuation-token"] = token if token
    stub_request(:get, "#{ENDPOINT}/media").with(query: hash_including(query))
      .to_return(body: list_xml(keys, next_token), headers: xml)
  end

  def xml = {"Content-Type" => "application/xml"}

  def list_xml(keys, next_token = nil)
    contents = keys.map { |key| "<Contents><Key>#{ERB::Util.html_escape(key)}</Key><Size>1</Size></Contents>" }.join
    more = next_token ? "<IsTruncated>true</IsTruncated><NextContinuationToken>#{next_token}</NextContinuationToken>" : "<IsTruncated>false</IsTruncated>"
    "<ListBucketResult>#{more}#{contents}</ListBucketResult>"
  end
end
