require "aws-sdk-s3"

# A library in a bucket on AWS S3 or a compatible service (R2, B2, MinIO, ...).
#
# The library's path is s3://bucket or s3://bucket/prefix. Its username and
# password hold the access key ID and secret; when they are blank the AWS SDK
# looks for credentials itself (environment, ~/.aws, instance role).
#
# The endpoint can also be a port on this machine that leads somewhere else, such
# as `silo forward`, which reaches a Silo server over iroh.
class Library::S3Backend < Library::Backend
  DEFAULT_REGION = "us-east-1"

  # Browsers and FFmpeg keep using one URL while seeking, so it has to outlast a
  # long film that was paused halfway.
  URL_LIFETIME = 12.hours

  # Objects are often stored as application/octet-stream, which some browsers
  # refuse to show.
  CONTENT_TYPES = Canister::IMAGE_CONTENT_TYPES.merge(
    ".mp4" => "video/mp4",
    ".m4v" => "video/mp4",
    ".mov" => "video/mp4",
    ".webm" => "video/webm",
    ".mkv" => "video/x-matroska"
  ).freeze

  # Misdirected Request: how `silo forward` says it can't reach its server.
  UNREACHABLE_BEHIND_ENDPOINT = 421

  def list_files(extensions:)
    wanted = extensions.map(&:downcase)

    client.list_objects_v2(bucket: bucket, prefix: prefix).flat_map do |page|
      page.contents.filter_map do |object|
        path = object.key.delete_prefix(prefix)
        next if path.split("/").any? { |segment| segment.start_with?(".") } # as LocalBackend

        path if wanted.include?(File.extname(path).downcase.delete_prefix("."))
      end
    end
  rescue => e
    Rails.logger.error "S3 list_files error: #{e.message}"
    []
  end

  def file_exists?(relative_path)
    head(relative_path)
    true
  rescue
    false
  end

  def file_status(relative_path)
    head(relative_path)
    :present
  rescue Aws::S3::Errors::NotFound, Aws::S3::Errors::NoSuchKey
    confirmed_missing?(relative_path) ? :missing : :unknown
  rescue => e
    Rails.logger.warn "S3 file_status error: #{e.message}"
    :unknown
  end

  def populated?
    # The prefix itself can exist as an empty "folder" object.
    client.list_objects_v2(bucket: bucket, prefix: prefix, max_keys: 2)
      .contents.any? { |object| object.key != prefix }
  rescue => e
    Rails.logger.warn "S3 populated? error: #{e.message}"
    false
  end

  # Reachable if the service answers, as for HTTP. A key limited to one folder may
  # be refused here and still play videos, so other refusals don't count as down.
  def probe
    client.head_bucket(bucket: bucket)
    true
  rescue Aws::Errors::ServiceError => e
    status = e.context.http_response.status_code
    status < 500 && status != UNREACHABLE_BEHIND_ENDPOINT
  rescue => e
    Rails.logger.warn "Library #{library.id} (#{library.path}) unreachable: #{e.class}: #{e.message}"
    false
  end

  def ffmpeg_input(relative_path)
    presigned_url(relative_path)
  end

  # A URL that a browser can load from the bucket, without going through Canister.
  # In a browser on another machine, a loopback address would mean that machine.
  def direct_url(relative_path)
    return if loopback_endpoint?

    presigned_url(relative_path, response_content_type: CONTENT_TYPES[File.extname(relative_path).downcase])
  end

  def file_size(relative_path)
    head(relative_path).content_length
  rescue => e
    Rails.logger.warn "S3 file_size error: #{e.message}"
    nil
  end

  def file_version(relative_path)
    head(relative_path).etag
  rescue
    nil
  end

  def read_range(relative_path, range)
    bytes = case range
    when Range then "bytes=#{range.begin}-#{range.end}"
    when Integer then "bytes=#{range}-#{range + 64 * 1024 - 1}"
    end

    client.get_object(**{bucket: bucket, key: key(relative_path), range: bytes}.compact).body.read
  rescue => e
    Rails.logger.error "S3 read_range error: #{e.message}"
    nil
  end

  def stream_range(relative_path, range)
    object = {bucket: bucket, key: key(relative_path), range: "bytes=#{range.begin}-#{range.end}"}

    client.get_object(**object) do |chunk, headers|
      # Any other length means the service ignored Range, or the file has changed
      unless headers["content-length"].to_i == range.size
        raise "Range request for #{relative_path} returned #{headers["content-length"].inspect} bytes, not #{range.size}"
      end

      yield chunk
    end
  end

  def absolute_path(relative_path)
    nil
  end

  private

  def loopback_endpoint?
    return false if library.endpoint.blank?

    host = URI(library.endpoint).hostname
    host.casecmp?("localhost") || IPAddr.new(host).loopback?
  rescue IPAddr::Error # a name, not an address
    false
  end

  delegate :bucket, to: :library

  # Ends in a slash, so that s3://media/tv doesn't pick up tv-old/.
  def prefix
    folder = library.folder.to_s.chomp("/")
    folder.empty? ? "" : "#{folder}/"
  end

  def key(relative_path)
    "#{prefix}#{relative_path}"
  end

  # A HEAD 404 has no body to say what is missing: the object, the bucket, or the
  # service behind a proxy. A GET names the object, and an empty folder is more
  # likely a wrong or unmounted one than a library whose every file was deleted.
  def confirmed_missing?(relative_path)
    client.get_object(bucket: bucket, key: key(relative_path), range: "bytes=0-0")
    false
  rescue Aws::S3::Errors::NoSuchKey
    populated?
  rescue => e
    Rails.logger.warn "S3 file_status error: #{e.class}: #{e.message}"
    false
  end

  def head(relative_path)
    client.head_object(bucket: bucket, key: key(relative_path))
  end

  # Signed locally, without a request to the bucket.
  def presigned_url(relative_path, **options)
    Aws::S3::Presigner.new(client: client).presigned_url(
      :get_object, bucket: bucket, key: key(relative_path), expires_in: URL_LIFETIME.to_i, **options.compact
    )
  end

  def client
    @client ||= Aws::S3::Client.new(**client_options)
  end

  def client_options
    options = {
      region: library.region.presence || DEFAULT_REGION,
      # Not every compatible service implements the newer checksums.
      response_checksum_validation: "when_required",
      http_open_timeout: Library::HttpBackend::OPEN_TIMEOUT,
      http_read_timeout: Library::HttpBackend::READ_TIMEOUT,
      retry_limit: 1
    }

    if library.endpoint.present?
      options[:endpoint] = library.endpoint
      options[:force_path_style] = true
    end

    if library.username.present?
      options[:access_key_id] = library.username
      options[:secret_access_key] = library.password
    end

    options
  end
end
