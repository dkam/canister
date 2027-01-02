require "net/http"
require "uri"
require "set"

# Plain HTTP file server: static index, Apache/nginx autoindex, `rclone serve http`.
#
# All file access is standard HTTP (HEAD, GET + Range), so this is the base for
# any HTTP-based backend. Directory discovery crawls the server's HTML index.
#
# WebDAV is HTTP plus PROPFIND, so Library::WebdavBackend subclasses this and
# overrides only #list_files and #populated?.
class Library::HttpBackend < Library::Backend
  OPEN_TIMEOUT = 3  # seconds to establish the connection
  READ_TIMEOUT = 10 # seconds to wait for a response

  def list_files(extensions:)
    exts = extensions.map(&:downcase)
    root = URI.parse(ensure_trailing_slash(library.path))

    files = []
    queue = [root]
    visited = Set.new

    until queue.empty?
      dir = queue.shift
      next unless visited.add?(dir.to_s)

      body = fetch_index(dir)
      next unless body

      dirs, page_files = entries(body, dir, root, exts)
      files.concat(page_files)
      queue.concat(dirs)
    end

    files
  rescue => e
    Rails.logger.error "HTTP list_files error for #{library.path}: #{e.class}: #{e.message}"
    files || []
  end

  def file_exists?(relative_path)
    response = head(relative_path)
    response.is_a?(Net::HTTPSuccess)
  rescue
    false
  end

  def file_status(relative_path)
    case head(relative_path)
    when Net::HTTPSuccess then :present
    when Net::HTTPNotFound, Net::HTTPGone then :missing
    else :unknown
    end
  rescue => e
    Rails.logger.warn "HTTP file_status error: #{e.class}: #{e.message}"
    :unknown
  end

  def populated?
    root = URI.parse(ensure_trailing_slash(library.path))
    body = fetch_index(root)
    return false unless body

    entries(body, root, root, Canister::MEDIA_EXTENSIONS.map(&:downcase)).any?(&:present?)
  rescue => e
    Rails.logger.warn "HTTP populated? error: #{e.class}: #{e.message}"
    false
  end

  def ffmpeg_input(relative_path)
    uri = build_uri(relative_path)
    uri.user = library.username
    uri.password = library.password
    uri.to_s
  end

  def file_size(relative_path)
    response = head(relative_path)
    return nil unless response.is_a?(Net::HTTPSuccess)

    response["Content-Length"]&.to_i
  rescue
    nil
  end

  def file_version(relative_path)
    response = head(relative_path)
    response["ETag"] || response["Last-Modified"] if response.is_a?(Net::HTTPSuccess)
  rescue
    nil
  end

  def read_range(relative_path, range)
    uri = build_uri(relative_path)
    request = Net::HTTP::Get.new(uri.request_uri)
    authorize(request)

    if range.is_a?(Range)
      request["Range"] = "bytes=#{range.begin}-#{range.end}"
    elsif range.is_a?(Integer)
      request["Range"] = "bytes=#{range}-#{range + 64 * 1024 - 1}"
    end

    response = send_request(uri, request)
    response.is_a?(Net::HTTPSuccess) ? response.body : nil
  rescue => e
    Rails.logger.error "HTTP read_range error: #{e.message}"
    nil
  end

  def stream_range(relative_path, range, &block)
    uri = build_uri(relative_path)

    request = Net::HTTP::Get.new(uri.request_uri)
    authorize(request)
    request["Range"] = "bytes=#{range.begin}-#{range.end}"
    # Net::HTTP otherwise asks for gzip, which would break the byte offsets
    request["Accept-Encoding"] = "identity"

    http_client(uri).start do |http|
      http.request(request) do |response|
        # A 200 means the server ignored Range and is sending the whole file,
        # which is only right if the whole file is what we asked for
        whole_file = response.is_a?(Net::HTTPOK) && range.begin == 0 && response.content_length == range.size
        unless response.is_a?(Net::HTTPPartialContent) || whole_file
          raise IOError, "Range request for #{relative_path} returned #{response.code}"
        end

        response.read_body(&block)
      end
    end
  end

  def absolute_path(relative_path)
    nil
  end

  def local?
    false
  end

  # Reachable if the server answers at all — any HTTP response (even 404/405)
  # means the host is up. Only connection/DNS/timeout errors count as down.
  def probe
    uri = URI.parse(library.path)
    request = Net::HTTP::Head.new(uri.path.presence || "/")
    authorize(request)
    send_request(uri, request)
    true
  rescue => e
    Rails.logger.warn "Library #{library.id} (#{library.path}) unreachable: #{e.class}: #{e.message}"
    false
  end

  private

  def authorize(request)
    request.basic_auth(library.username, library.password) if library.username.present?
  end

  # For an answer that's read whole. It shares a connection if the caller is keeping one.
  def send_request(uri, request)
    HttpConnections.request(uri, request, open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT)
  end

  # A connection of its own, for streaming, which can be abandoned halfway
  def http_client(uri)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == "https"
    http.open_timeout = OPEN_TIMEOUT
    http.read_timeout = READ_TIMEOUT
    http
  end

  def head(relative_path)
    uri = build_uri(relative_path)
    request = Net::HTTP::Head.new(uri.request_uri)
    authorize(request)
    send_request(uri, request)
  end

  def build_uri(relative_path)
    encoded = relative_path.split("/").map { |segment| URI.encode_uri_component(segment) }.join("/")
    URI.join(library.path, encoded)
  end

  # Parse one directory page. Returns [subdir_uris, relative_file_paths].
  # Pure (no network) so it can be unit-tested against sample autoindex HTML.
  def entries(html, dir_uri, root, exts)
    require "nokogiri"

    dirs = []
    files = []

    Nokogiri::HTML(html).css("a[href]").each do |link|
      href = link["href"].to_s.strip
      next if href.empty? || href.start_with?("?", "#") # sort links, anchors
      next if href == "../" || href.start_with?("../")  # parent links

      target = begin
        dir_uri.merge(href)
      rescue URI::Error
        next
      end

      next unless under_root?(target, root)
      next if target.path == dir_uri.path # link back to self

      if href.end_with?("/")
        dirs << target
      else
        basename = File.basename(target.path)
        next if basename.start_with?(".") # dotfiles incl. macOS AppleDouble (._*)
        ext = File.extname(target.path).downcase.delete_prefix(".")
        files << relative_to(target, root) if exts.include?(ext)
      end
    end

    [dirs, files]
  end

  def under_root?(uri, root)
    uri.host == root.host && uri.port == root.port && uri.path.start_with?(root.path)
  end

  def relative_to(uri, root)
    URI.decode_uri_component(uri.path.delete_prefix(root.path)).sub(%r{^/}, "")
  end

  def fetch_index(uri)
    request = Net::HTTP::Get.new(uri.request_uri)
    authorize(request)
    response = send_request(uri, request)
    response.is_a?(Net::HTTPSuccess) ? response.body : nil
  rescue => e
    Rails.logger.warn "HTTP index fetch failed for #{uri}: #{e.class}: #{e.message}"
    nil
  end

  def ensure_trailing_slash(path)
    path.end_with?("/") ? path : "#{path}/"
  end
end
