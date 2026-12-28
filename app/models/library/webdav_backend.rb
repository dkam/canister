require "net/http"
require "uri"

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

  def populated?
    response = propfind("", depth: "1")
    return false unless response.is_a?(Net::HTTPSuccess)

    # The first response is the root itself.
    Nokogiri::XML(response.body).remove_namespaces!.xpath("//response").size > 1
  rescue => e
    Rails.logger.warn "WebDAV populated? error: #{e.class}: #{e.message}"
    false
  end

  private

  def propfind(path, depth: "infinity")
    uri = URI.join(library.path, path)
    http = http_client(uri)

    request = Net::HTTP::Propfind.new(uri.request_uri)
    request.basic_auth(library.username, library.password) if library.username.present?
    request["Depth"] = depth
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

      path = URI.decode_uri_component(href).sub(%r{^/}, "")
      path unless path.split("/").any? { |segment| segment.start_with?(".") } # as LocalBackend
    end.compact
  end
end
