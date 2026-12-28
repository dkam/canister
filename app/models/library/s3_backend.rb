require "aws-sdk-s3"

# A library in a bucket on AWS S3 or a compatible service (R2, B2, MinIO, ...).
#
# The library's path is s3://bucket or s3://bucket/prefix. Its username and
# password hold the access key ID and secret; when they are blank the AWS SDK
# looks for credentials itself (environment, ~/.aws, instance role).
class Library::S3Backend < Library::Backend
  DEFAULT_REGION = "us-east-1"

  # Browsers and FFmpeg keep using one URL while seeking, so it has to outlast a
  # long film that was paused halfway.
  URL_LIFETIME = 12.hours

  # Objects are often stored as application/octet-stream, which some browsers
  # refuse to play.
  CONTENT_TYPES = {
    ".mp4" => "video/mp4",
    ".m4v" => "video/mp4",
    ".mov" => "video/mp4",
    ".webm" => "video/webm",
    ".mkv" => "video/x-matroska"
  }.freeze

  def list_files(extensions:)
    wanted = extensions.map(&:downcase)

    client.list_objects_v2(bucket: bucket, prefix: prefix).flat_map do |page|
      page.contents.filter_map do |object|
        extension = File.extname(object.key).downcase.delete_prefix(".")
        object.key.delete_prefix(prefix) if wanted.include?(extension)
      end
    end
  rescue => e
    Rails.logger.error "S3 list_files error: #{e.message}"
    []
  end

  def file_exists?(relative_path)
    file_status(relative_path) == :present
  end

  def file_status(relative_path)
    head(relative_path)
    :present
  rescue Aws::S3::Errors::NotFound, Aws::S3::Errors::NoSuchKey
    # A missing bucket is a 404 as well.
    available? ? :missing : :unknown
  rescue => e
    Rails.logger.warn "S3 file_status error: #{e.message}"
    :unknown
  end

  def available?
    # The prefix itself can exist as an empty "folder" object.
    client.list_objects_v2(bucket: bucket, prefix: prefix, max_keys: 2)
      .contents.any? { |object| object.key != prefix }
  rescue => e
    Rails.logger.warn "S3 available? error: #{e.message}"
    false
  end

  def ffmpeg_input(relative_path)
    presigned_url(relative_path)
  end

  # A URL that a browser can play from the bucket, without going through Canister.
  def direct_url(relative_path)
    presigned_url(relative_path, response_content_type: CONTENT_TYPES[File.extname(relative_path).downcase])
  end

  def file_size(relative_path)
    head(relative_path).content_length
  rescue => e
    Rails.logger.warn "S3 file_size error: #{e.message}"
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

  def absolute_path(relative_path)
    nil
  end

  private

  def bucket
    location.first
  end

  # Ends in a slash, so that s3://media/tv doesn't pick up tv-old/.
  def prefix
    folder = location.last.to_s.chomp("/")
    folder.empty? ? "" : "#{folder}/"
  end

  def location
    library.path.delete_prefix("s3://").split("/", 2)
  end

  def key(relative_path)
    "#{prefix}#{relative_path}"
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
      http_open_timeout: 5,
      http_read_timeout: 30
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
