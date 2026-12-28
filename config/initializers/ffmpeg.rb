require "net/http"
require "streamio-ffmpeg"

# FFMPEG::Movie checks that a remote file exists with a HEAD request. That fails
# for a presigned S3 URL, which is only valid for GET, and it ignores credentials
# in the URL and HTTPS on any port but 443. Ask for the first byte instead.
module RemoteMovieCheck
  # Movie#size reads this, and a one-byte response would report a length of 1.
  module FullLength
    def content_length
      self["Content-Range"].to_s[%r{/(\d+)\z}, 1]&.to_i || super
    end
  end

  protected

  def head(location = @path, limit = FFMPEG.max_http_redirect_attempts)
    uri = URI(location.to_s)
    response = first_byte(uri)
    return response.extend(FullLength) unless response.is_a?(Net::HTTPRedirection)
    raise FFMPEG::HTTPTooManyRequests if limit.zero?

    head(uri + response["Location"], limit - 1)
  rescue SocketError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout
    nil
  end

  private

  def first_byte(uri)
    request = Net::HTTP::Get.new(uri.request_uri, "Range" => "bytes=0-0")
    request.basic_auth(URI.decode_uri_component(uri.user), URI.decode_uri_component(uri.password.to_s)) if uri.user

    Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 5, read_timeout: 30) do |http|
      # Returning from the block leaves the body unread, in case the server
      # ignores Range and sends the whole file.
      http.request(request) { |response| return response }
    end
  end
end

FFMPEG::Movie.prepend(RemoteMovieCheck)
