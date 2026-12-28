require "test_helper"

class FfmpegInitializerTest < ActiveSupport::TestCaseWithoutFixtures
  test "remote files are checked with a one-byte GET that carries the URL's credentials" do
    stub_request(:get, "https://files.test:8443/a.mp4?X-Amz-Signature=abc")
      .with(headers: {"Range" => "bytes=0-0"}, basic_auth: ["user", "p@ss"])
      .to_return(status: 206, body: "x", headers: {"Content-Range" => "bytes 0-0/4096", "Content-Length" => "1"})

    response = head("https://user:p%40ss@files.test:8443/a.mp4?X-Amz-Signature=abc")

    assert_kind_of Net::HTTPSuccess, response
    assert_equal 4096, response.content_length
  end

  test "redirects are followed" do
    stub_request(:get, "http://files.test/a.mp4").to_return(status: 302, headers: {"Location" => "/b.mp4"})
    stub_request(:get, "http://files.test/b.mp4").to_return(status: 206)

    assert_kind_of Net::HTTPSuccess, head("http://files.test/a.mp4")
  end

  test "an unreachable server counts as a missing file" do
    stub_request(:get, "http://files.test/a.mp4").to_timeout

    assert_raises(Errno::ENOENT) { FFMPEG::Movie.new("http://files.test/a.mp4") }
  end

  private

  def head(url) = FFMPEG::Movie.allocate.send(:head, url)
end
