require "net/http"
require "uri"
require "cgi"

# WebDAV is HTTP plus PROPFIND. File access (HEAD/GET/range, ffmpeg_input,
# reachability) is inherited from Library::HttpBackend; only directory
# discovery differs — one PROPFIND with Depth: infinity instead of crawling
# HTML autoindex pages.
class Library::WebdavBackend < Library::HttpBackend
  def list_files(extensions:)
    response = propfind("/")
    return [] unless response.is_a?(Net::HTTPSuccess)

    parse_propfind_response(response.body, extensions)
  rescue => e
    Rails.logger.error "WebDAV list_files error: #{e.message}"
    []
  end

  private

  def propfind(path)
    uri = URI.join(library.path, path)
    http = http_client(uri)

    request = Net::HTTP::Propfind.new(uri.request_uri)
    request.basic_auth(library.username, library.password) if library.username.present?
    request["Depth"] = "infinity"
    request["Content-Type"] = "application/xml"
    request.body = '<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:displayname/><d:resourcetype/><d:getcontentlength/></d:prop></d:propfind>'

    http.request(request)
  end

  def parse_propfind_response(body, extensions)
    require "nokogiri"

    doc = Nokogiri::XML(body)
    doc.remove_namespaces!

    responses = doc.xpath("//response")
    responses.map do |resp|
      href = resp.xpath("./href").text
      resource_type = resp.xpath("./propstat/prop/resourcetype")
      is_collection = resource_type.children.any? { |c| c.name == "collection" }

      next nil if is_collection

      ext = File.extname(href).downcase.delete_prefix(".")
      next nil unless extensions.map(&:downcase).include?(ext)

      CGI.unescape(href).sub(%r{^/}, "")
    end.compact
  end
end
